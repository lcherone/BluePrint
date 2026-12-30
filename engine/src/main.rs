//! Local App Server relay and validated portable artifact storage.
use base64::{engine::general_purpose::STANDARD, Engine};
use serde_json::{json, Value};
use sha2::{Digest, Sha256};
use std::{
    cell::RefCell,
    collections::{HashMap, HashSet},
    ffi::CString,
    fs,
    io::{self, BufRead, Read, Write},
    os::fd::{AsRawFd, FromRawFd},
    os::unix::{ffi::OsStrExt, fs::MetadataExt, process::CommandExt},
    path::{Component, Path, PathBuf},
    process::{Command, Stdio},
    sync::atomic::{AtomicBool, AtomicU64, AtomicUsize, Ordering},
    sync::{mpsc, Arc, Mutex},
    thread,
    time::{Duration, Instant},
};

type Result<T> = std::result::Result<T, Box<dyn std::error::Error>>;
const LIMIT: usize = 12_000_000;
// Native image inputs can be large, but one malformed frame or a stalled
// peer must not grow the helper's buffers without limit.
const MAX_FRAME_BYTES: usize = 256 * 1024 * 1024;

/// Fingerprint exact file contents, including empty files.
fn hash(bytes: &[u8]) -> String {
    format!("{:x}", Sha256::digest(bytes))
}

/// The selected project directory is an identity as well as a path. Retain its
/// descriptor so replacing the path cannot redirect an approved operation.
struct SelectedRoot {
    path: PathBuf,
    directory: fs::File,
    artifact_hashes: RefCell<HashMap<String, (ArtifactStamp, String)>>,
}

impl SelectedRoot {
    /// Resolve the user-selected root and open it without following later symlinks.
    fn open(path: &Path) -> Result<Self> {
        if !path.is_absolute() {
            return Err("Project root must be an absolute directory path".into());
        }
        let path = path.canonicalize()?;
        let mut directory = fs::File::open("/")?;
        for component in path.components() {
            let Component::Normal(name) = component else {
                if component == Component::RootDir {
                    continue;
                }
                return Err("Invalid project directory".into());
            };
            directory = open_directory(&directory, &CString::new(name.as_bytes())?)?;
        }
        let selected = Self {
            path,
            directory,
            artifact_hashes: RefCell::new(HashMap::new()),
        };
        selected.verify()?;
        Ok(selected)
    }

    /// Reject a project whose path has disappeared or acquired a different identity.
    fn verify(&self) -> Result<()> {
        let selected = self.directory.metadata()?;
        let current = fs::symlink_metadata(&self.path)
            .map_err(|_| "Project directory is unavailable; select the project again")?;
        if !current.is_dir()
            || current.dev() != selected.dev()
            || current.ino() != selected.ino()
            || self.path.canonicalize()? != self.path
        {
            return Err("Project directory changed; select the project again".into());
        }
        Ok(())
    }
}

/// Open one ordinary child directory without following symbolic links.
fn open_directory(parent: &fs::File, name: &CString) -> io::Result<fs::File> {
    let flags = libc::O_RDONLY | libc::O_DIRECTORY | libc::O_NOFOLLOW | libc::O_CLOEXEC;
    let fd = unsafe { libc::openat(parent.as_raw_fd(), name.as_ptr(), flags) };
    if fd < 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(unsafe { fs::File::from_raw_fd(fd) })
}

/// Require an ordinary relative path rooted in the portable workbook.
fn validate_workbook_path(relative: &Path) -> Result<()> {
    let parts: Vec<_> = relative.components().collect();
    if parts.len() < 2
        || parts[0] != Component::Normal(".blueprint".as_ref())
        || parts.iter().any(|c| !matches!(c, Component::Normal(_)))
    {
        return Err("Invalid artifact path".into());
    }
    Ok(())
}

/// External Markdown plans may use either common extension and any filename case.
fn is_markdown(relative: &Path) -> bool {
    relative
        .extension()
        .and_then(|e| e.to_str())
        .is_some_and(|ext| ext.eq_ignore_ascii_case("md") || ext.eq_ignore_ascii_case("markdown"))
}

/// Check whether an artifact's relative location and extension are supported.
fn validate_artifact_path(relative: &Path) -> Result<()> {
    validate_workbook_path(relative)?;
    let ext = relative.extension().and_then(|e| e.to_str()).unwrap_or("");
    if !is_markdown(relative) && !matches!(ext, "html" | "png" | "jpg" | "jpeg" | "webp") {
        return Err("Unsupported artifact format".into());
    }
    if ext == "html" && !relative.starts_with(".blueprint/designs") {
        return Err("HTML belongs in the design directory".into());
    }
    if matches!(ext, "png" | "jpg" | "jpeg" | "webp")
        && !relative.starts_with(".blueprint/designs")
        && !relative.starts_with(".blueprint/assets")
    {
        return Err("Images belong in the design or asset directory".into());
    }
    Ok(())
}

/// Reject symlinks and non-ordinary files along an approved artifact path.
fn checked_path(root: &Path, relative: &str, _create: bool) -> Result<PathBuf> {
    let relative = Path::new(relative);
    validate_artifact_path(relative)?;
    let parts: Vec<_> = relative.components().collect();
    if fs::symlink_metadata(root)?.file_type().is_symlink() {
        return Err("Project root changed".into());
    }
    let mut path = root.to_path_buf();
    for (i, part) in parts.iter().enumerate() {
        path.push(part.as_os_str());
        match fs::symlink_metadata(&path) {
            Ok(meta) => {
                if meta.file_type().is_symlink() {
                    return Err("Symlink rejected".into());
                }
                if i + 1 < parts.len() && !meta.is_dir() {
                    return Err("Invalid directory".into());
                }
                if i + 1 == parts.len() && !meta.is_file() {
                    return Err("Invalid file".into());
                }
            }
            Err(e) if e.kind() == io::ErrorKind::NotFound => {}
            Err(e) => return Err(e.into()),
        }
    }
    Ok(path)
}

/// Open each artifact directory component without following symlinks, starting
/// at the exact project directory originally selected.
fn parent_fd(root: &SelectedRoot, relative: &str, create: bool) -> Result<(fs::File, CString)> {
    root.verify()?;
    checked_path(&root.path, relative, false)?;
    workbook_parent_fd(root, relative, create)
}

/// Pin a workbook parent even for an inventory-only file format, without opening the file.
fn workbook_parent_fd(
    root: &SelectedRoot,
    relative: &str,
    create: bool,
) -> Result<(fs::File, CString)> {
    root.verify()?;
    validate_workbook_path(Path::new(relative))?;
    let mut parts = Path::new(relative).components().peekable();
    let mut current = root.directory.try_clone()?;
    while let Some(part) = parts.next() {
        let Component::Normal(name) = part else {
            return Err("Invalid path component".into());
        };
        let name = CString::new(name.as_bytes())?;
        if parts.peek().is_none() {
            return Ok((current, name));
        }
        current = match open_directory(&current, &name) {
            Ok(directory) => directory,
            Err(error) if create && error.kind() == io::ErrorKind::NotFound => {
                let created = unsafe { libc::mkdirat(current.as_raw_fd(), name.as_ptr(), 0o755) };
                if created < 0 && io::Error::last_os_error().kind() != io::ErrorKind::AlreadyExists
                {
                    return Err(io::Error::last_os_error().into());
                }
                open_directory(&current, &name)?
            }
            Err(error) => return Err(error.into()),
        };
    }
    Err("Missing artifact name".into())
}

/// Confirm that a previously pinned parent still occupies the approved project path.
fn verify_parent_identity(root: &SelectedRoot, relative: &str, parent: &fs::File) -> Result<()> {
    let (current, _) = parent_fd(root, relative, false)?;
    let expected = parent.metadata()?;
    let observed = current.metadata()?;
    if expected.dev() != observed.dev() || expected.ino() != observed.ino() {
        return Err("Artifact directory changed. Reload before editing".into());
    }
    Ok(())
}

/// Open an approved ordinary artifact without following a symlink or blocking
/// on a device. Reading is separately bounded to the artifact limit.
fn open_pinned(parent: &fs::File, name: &CString) -> Result<Option<fs::File>> {
    let fd = unsafe {
        libc::openat(
            parent.as_raw_fd(),
            name.as_ptr(),
            libc::O_RDONLY | libc::O_NOFOLLOW | libc::O_NONBLOCK | libc::O_CLOEXEC,
        )
    };
    if fd < 0 {
        let error = io::Error::last_os_error();
        if error.kind() == io::ErrorKind::NotFound {
            return Ok(None);
        }
        return Err(error.into());
    }
    let file = unsafe { fs::File::from_raw_fd(fd) };
    let meta = file.metadata()?;
    if !meta.is_file() || meta.len() > LIMIT as u64 {
        return Err("Invalid artifact file".into());
    }
    check_artifact_link_count(&meta)?;
    Ok(Some(file))
}

/// Exclude aliases which may share an inode with source or an external file.
fn check_artifact_link_count(meta: &fs::Metadata) -> Result<()> {
    match meta.nlink() {
        1 => Ok(()),
        0 => Err("Artifact disappeared during read".into()),
        _ => Err("Untrusted hard-link alias; copy the file into the project instead".into()),
    }
}

/// Read bounded bytes from an already verified ordinary artifact.
fn read_limited(file: &fs::File) -> Result<Vec<u8>> {
    let mut bytes = Vec::new();
    file.take(LIMIT as u64 + 1).read_to_end(&mut bytes)?;
    if bytes.len() > LIMIT {
        return Err("Artifact exceeds size limit".into());
    }
    check_artifact_link_count(&file.metadata()?)?;
    Ok(bytes)
}

/// Reject contents whose metadata changed since the caller established its read snapshot.
fn read_unchanged(file: &fs::File, before: &ArtifactStamp) -> Result<Vec<u8>> {
    let bytes = read_limited(file)?;
    let after = file.metadata()?;
    check_artifact_link_count(&after)?;
    if ArtifactStamp::from_metadata(&after) != *before {
        return Err("Artifact changed during read. Reload and retry".into());
    }
    Ok(bytes)
}

/// Read exact contents for authorization checks; never use the preview cache.
fn read_pinned(parent: &fs::File, name: &CString) -> Result<Option<Vec<u8>>> {
    match open_pinned(parent, name)? {
        Some(file) => {
            let before = ArtifactStamp::from_metadata(&file.metadata()?);
            Ok(Some(read_unchanged(&file, &before)?))
        }
        None => Ok(None),
    }
}

/// Identify unchanged artifact files using the kernel's identity and timestamp
/// fields. Including change time detects in-place edits with preserved mtime.
#[derive(PartialEq, Eq)]
struct ArtifactStamp {
    device: u64,
    inode: u64,
    size: u64,
    modified: (i64, i64),
    changed: (i64, i64),
}

impl ArtifactStamp {
    /// Capture metadata from the pinned descriptor, never from a symlink.
    fn from_metadata(meta: &fs::Metadata) -> Self {
        Self {
            device: meta.dev(),
            inode: meta.ino(),
            size: meta.len(),
            modified: (meta.mtime(), meta.mtime_nsec()),
            changed: (meta.ctime(), meta.ctime_nsec()),
        }
    }
}

/// Write and synchronize a uniquely named temporary file in the pinned
/// directory before installing it atomically. Failed commits clean up the
/// staging file; the final destination is never opened for partial writes.
fn stage_file(
    parent: &fs::File,
    bytes: &[u8],
    mode: libc::mode_t,
    commit: impl FnOnce(&CString) -> Result<()>,
) -> Result<()> {
    static NEXT: AtomicU64 = AtomicU64::new(0);
    let mut attempts = 0;
    let (name, mut temporary) = loop {
        attempts += 1;
        let name = CString::new(format!(
            ".blueprint-tmp-{}-{}",
            std::process::id(),
            NEXT.fetch_add(1, Ordering::Relaxed)
        ))?;
        let fd = unsafe {
            libc::openat(
                parent.as_raw_fd(),
                name.as_ptr(),
                libc::O_WRONLY | libc::O_CREAT | libc::O_EXCL | libc::O_NOFOLLOW | libc::O_CLOEXEC,
                mode as libc::c_int,
            )
        };
        if fd >= 0 {
            break (name, unsafe { fs::File::from_raw_fd(fd) });
        }
        let error = io::Error::last_os_error();
        if error.kind() != io::ErrorKind::AlreadyExists {
            return Err(error.into());
        }
        if attempts == 16 {
            return Err("Unable to allocate a unique artifact staging file".into());
        }
    };
    let result = (|| -> Result<()> {
        temporary.write_all(bytes)?;
        temporary.sync_all()?;
        commit(&name)
    })();
    if result.is_err() {
        unsafe { libc::unlinkat(parent.as_raw_fd(), name.as_ptr(), 0) };
    }
    result
}

#[cfg(test)]
thread_local! {
    static BEFORE_ARTIFACT_COMMIT: RefCell<Option<Box<dyn FnOnce()>>> = RefCell::new(None);
    static AFTER_ARTIFACT_CAPTURE: RefCell<Option<Box<dyn FnOnce()>>> = RefCell::new(None);
}

/// Move a directory entry without overwriting any entry at the destination.
fn rename_exclusive(parent: &fs::File, from: &CString, to: &CString) -> io::Result<()> {
    let fd = parent.as_raw_fd();
    if unsafe { libc::renameatx_np(fd, from.as_ptr(), fd, to.as_ptr(), libc::RENAME_EXCL) } < 0 {
        return Err(io::Error::last_os_error());
    }
    Ok(())
}

/// Capture the actual entry at commit before validating the revision to discard.
/// An exclusive rollback preserves both entries if an editor recreates the path.
fn commit_existing_artifact(
    root: &SelectedRoot,
    relative: &str,
    parent: &fs::File,
    name: &CString,
    expected: &Value,
    replacement: Option<&CString>,
) -> Result<()> {
    let mut nonce = [0u64; 2];
    unsafe { libc::arc4random_buf(nonce.as_mut_ptr().cast(), std::mem::size_of_val(&nonce)) };
    let prefix = format!(".blueprint-recovery-{:016x}{:016x}", nonce[0], nonce[1]);
    let mut recovery_name = prefix.into_bytes();
    let suffix = b".backup";
    if recovery_name.len() + 1 + name.as_bytes().len() + suffix.len() <= 255 {
        recovery_name.push(b'-');
        recovery_name.extend_from_slice(name.as_bytes());
    }
    recovery_name.extend_from_slice(suffix);
    let recovery = CString::new(recovery_name)?;

    rename_exclusive(parent, name, &recovery)
        .map_err(|error| format!("Concurrent edit conflict at {relative}: {error}"))?;
    #[cfg(test)]
    AFTER_ARTIFACT_CAPTURE.with(|hook| hook.borrow_mut().take().map(|run| run()));
    let recovery_path =
        Path::new(relative).with_file_name(std::ffi::OsStr::from_bytes(recovery.as_bytes()));
    let result = (|| -> Result<()> {
        let captured = read_pinned(parent, &recovery)?
            .map(|bytes| json!(hash(&bytes)))
            .unwrap_or(Value::Null);
        if captured != *expected {
            return Err("Captured revision differs from the expected revision".into());
        }
        verify_parent_identity(root, relative, parent)?;
        if let Some(staged) = replacement {
            rename_exclusive(parent, staged, name)?;
        }
        Ok(())
    })();

    if let Err(error) = result {
        return match rename_exclusive(parent, &recovery, name) {
            Ok(()) => Err(format!("Concurrent edit conflict at {relative}: {error}").into()),
            Err(rollback) => Err(format!(
                "Concurrent edit conflict at {relative}: {error}. Restore failed ({rollback}). Captured entry retained as {} in the original directory.",
                recovery_path.display()
            ).into()),
        };
    }

    if unsafe { libc::unlinkat(parent.as_raw_fd(), recovery.as_ptr(), 0) } < 0 {
        return Err(format!(
            "Committed {relative}, but could not remove recovery entry {}: {}",
            recovery_path.display(),
            io::Error::last_os_error()
        )
        .into());
    }
    Ok(())
}

/// Publish replacement data relative to a pinned directory after checking its expected revision.
fn replace_pinned(
    root: &SelectedRoot,
    relative: &str,
    expected: &Value,
    bytes: &[u8],
) -> Result<()> {
    let (parent, name) = parent_fd(root, relative, true)?;
    let current_hash = || -> Result<Value> {
        Ok(read_pinned(&parent, &name)?
            .map(|b| json!(hash(&b)))
            .unwrap_or(Value::Null))
    };
    let observed = current_hash()?;
    verify_parent_identity(root, relative, &parent)?;
    if observed != *expected {
        return Err("External edit conflict; reload before editing".into());
    }
    if *expected == json!(hash(bytes)) {
        return Ok(());
    }
    stage_file(&parent, bytes, 0o600, |temp_name| {
        verify_parent_identity(root, relative, &parent)?;
        if current_hash()? != *expected {
            return Err("Concurrent edit conflict".into());
        }
        verify_parent_identity(root, relative, &parent)?;
        #[cfg(test)]
        BEFORE_ARTIFACT_COMMIT.with(|hook| hook.borrow_mut().take().map(|run| run()));
        if expected.is_null() {
            rename_exclusive(&parent, temp_name, &name)?;
        } else {
            commit_existing_artifact(root, relative, &parent, &name, expected, Some(temp_name))?;
        }
        Ok(())
    })
}

/// Save an artifact only when its previously observed hash matches.
fn write_artifact(
    root: &SelectedRoot,
    relative: &str,
    expected: &Value,
    text: &str,
) -> Result<Value> {
    if text.len() > LIMIT {
        return Err("Artifact exceeds size limit".into());
    }
    if !is_markdown(Path::new(relative))
        && Path::new(relative).extension().and_then(|e| e.to_str()) != Some("html")
    {
        return Err("Only text artifacts may be edited".into());
    }
    replace_pinned(root, relative, expected, text.as_bytes())?;
    Ok(json!({"hash":hash(text.as_bytes()),"text":text}))
}

/// Import a PNG generated or selected by the application into a scoped artifact path.
fn write_image(
    root: &SelectedRoot,
    relative: &str,
    expected: &Value,
    encoded: &str,
) -> Result<Value> {
    if !relative.ends_with(".png") || encoded.len() > LIMIT * 2 {
        return Err("Invalid image".into());
    }
    let bytes = STANDARD.decode(encoded)?;
    if bytes.len() > LIMIT || !bytes.starts_with(b"\x89PNG\r\n\x1a\n") {
        return Err("Invalid PNG".into());
    }
    replace_pinned(root, relative, expected, &bytes)?;
    Ok(json!({"hash":hash(&bytes),"text":""}))
}

/// Remove an app-created artifact only while it still matches the saved revision.
fn remove_artifact(root: &SelectedRoot, relative: &str, expected: &Value) -> Result<Value> {
    let (parent, name) = parent_fd(root, relative, false)?;
    let current = read_pinned(&parent, &name)?
        .map(|b| json!(hash(&b)))
        .unwrap_or(Value::Null);
    if expected.is_null() || current != *expected {
        return Err("External edit conflict".into());
    }
    verify_parent_identity(root, relative, &parent)?;
    #[cfg(test)]
    BEFORE_ARTIFACT_COMMIT.with(|hook| hook.borrow_mut().take().map(|run| run()));
    commit_existing_artifact(root, relative, &parent, &name, expected, None)?;
    Ok(json!(true))
}

/// Count exact encoded JSON bytes as artifacts are collected, without
/// allocating a duplicate serialization. Reserve space for the reply envelope
/// so no full snapshot can exceed the protocol frame limit.
struct SnapshotBudget {
    remaining: usize,
    exhausted: bool,
}

impl SnapshotBudget {
    /// Charge a complete item and its array separator against the shared budget.
    fn record(&mut self, item: &Value) -> Result<()> {
        if self.write_all(b",").is_err() || serde_json::to_writer(&mut *self, item).is_err() {
            return Err("Project artifact listing exceeds the protocol size limit. Reduce the size of the portable documents and retry.".into());
        }
        Ok(())
    }
}

impl Write for SnapshotBudget {
    fn write(&mut self, bytes: &[u8]) -> io::Result<usize> {
        if bytes.len() > self.remaining {
            self.exhausted = true;
            return Err(io::Error::new(
                io::ErrorKind::InvalidData,
                "Artifact snapshot is too large",
            ));
        }
        self.remaining -= bytes.len();
        Ok(bytes.len())
    }

    fn flush(&mut self) -> io::Result<()> {
        Ok(())
    }
}

/// Collect usable portable documents and identify individual artifacts that
/// could not be read. A failed project-root check still fails the whole request.
struct ArtifactScan {
    files: Vec<Value>,
    other_files: Vec<Value>,
    warnings: Vec<Value>,
    force: bool,
    digest_only: bool,
    budget: SnapshotBudget,
}

impl ArtifactScan {
    /// Initialize a bounded scan, reserving enough room for the surrounding
    /// response metadata when used on the wire.
    fn new(force: bool, digest_only: bool, limit: usize) -> Self {
        Self {
            files: Vec::new(),
            other_files: Vec::new(),
            warnings: Vec::new(),
            force,
            digest_only,
            budget: SnapshotBudget {
                remaining: limit,
                exhausted: false,
            },
        }
    }

    /// Scan the current project and remove cached fingerprints for artifacts
    /// that disappeared or could not be read.
    fn collect(root: &SelectedRoot, force: bool, digest_only: bool) -> Result<Self> {
        let mut scan = Self::new(force, digest_only, MAX_FRAME_BYTES - 1024);
        list_files(root, &root.path.join(".blueprint"), &mut scan)?;
        root.verify()?;
        scan.files
            .sort_by_key(|v| v["path"].as_str().unwrap_or("").to_owned());
        scan.other_files
            .sort_by_key(|v| v["path"].as_str().unwrap_or("").to_owned());
        scan.warnings.sort_by(|left, right| {
            left["path"]
                .as_str()
                .cmp(&right["path"].as_str())
                .then_with(|| left["message"].as_str().cmp(&right["message"].as_str()))
        });
        let paths: HashSet<_> = scan
            .files
            .iter()
            .filter_map(|v| v["path"].as_str())
            .collect();
        root.artifact_hashes
            .borrow_mut()
            .retain(|path, _| paths.contains(path.as_str()));
        Ok(scan)
    }

    /// Derive an unambiguous revision from sorted paths, exact fingerprints
    /// and scan warnings. Avoid hashing full document bodies a second time.
    fn revision(&self) -> Result<String> {
        let files: Vec<_> = self
            .files
            .iter()
            .map(|file| json!({"path":file["path"],"hash":file["hash"]}))
            .collect();
        Ok(hash(&serde_json::to_vec(
            &json!({"files":files,"otherFiles":self.other_files,"warnings":self.warnings}),
        )?))
    }

    /// Add a verified artifact only while the complete response remains bounded.
    fn push(&mut self, file: Value) -> Result<()> {
        self.budget.record(&file)?;
        self.files.push(file);
        Ok(())
    }

    /// Retain metadata for unsupported supporting files without reading their contents or granting write access.
    fn push_other(&mut self, root: &SelectedRoot, relative: &str) -> Result<()> {
        let (parent, name) = workbook_parent_fd(root, relative, false)?;
        let mut stat = std::mem::MaybeUninit::<libc::stat>::uninit();
        if unsafe {
            libc::fstatat(
                parent.as_raw_fd(),
                name.as_ptr(),
                stat.as_mut_ptr(),
                libc::AT_SYMLINK_NOFOLLOW,
            )
        } < 0
        {
            return Err(io::Error::last_os_error().into());
        }
        let stat = unsafe { stat.assume_init() };
        if stat.st_mode & libc::S_IFMT != libc::S_IFREG {
            return Err("Supporting file changed or is not an ordinary file".into());
        }
        let (current_parent, _) = workbook_parent_fd(root, relative, false)?;
        let original = parent.metadata()?;
        let current = current_parent.metadata()?;
        if original.dev() != current.dev() || original.ino() != current.ino() {
            return Err("Supporting file directory changed".into());
        }
        let stamp = format!(
            "{}:{}:{}:{}:{}:{}:{}",
            stat.st_dev,
            stat.st_ino,
            stat.st_size,
            stat.st_mtime,
            stat.st_mtime_nsec,
            stat.st_ctime,
            stat.st_ctime_nsec
        );
        let file = json!({"path":relative,"stamp":hash(stamp.as_bytes())});
        self.budget.record(&file)?;
        self.other_files.push(file);
        Ok(())
    }

    /// Report the affected portable path rather than exposing unrelated locations.
    fn warn(
        &mut self,
        root: &SelectedRoot,
        path: &Path,
        error: &dyn std::error::Error,
    ) -> Result<()> {
        let relative = path
            .strip_prefix(&root.path)
            .unwrap_or(Path::new(".blueprint"));
        let warning = json!({"path":relative.to_string_lossy(),"message":error.to_string()});
        self.budget.record(&warning)?;
        self.warnings.push(warning);
        Ok(())
    }
}

/// Read one approved artifact for the snapshot. A conditional digest-only
/// scan can reuse fingerprints for unchanged files, including text already
/// validated as UTF-8. Full snapshots always load actual document bodies.
fn scan_artifact(
    root: &SelectedRoot,
    relative: &str,
    scan: &ArtifactScan,
) -> Result<Option<Value>> {
    let (parent, name) = parent_fd(root, relative, false)?;
    let Some(file) = open_pinned(&parent, &name)? else {
        return Ok(None);
    };
    let is_text = is_markdown(Path::new(relative))
        || Path::new(relative).extension().and_then(|e| e.to_str()) == Some("html");
    let needs_text = is_text && !scan.digest_only;
    let metadata = file.metadata()?;
    check_artifact_link_count(&metadata)?;
    let before = ArtifactStamp::from_metadata(&metadata);
    if !scan.force && !needs_text {
        if let Some((stamp, cached)) = root.artifact_hashes.borrow().get(relative) {
            if *stamp == before {
                return Ok(Some(json!({"hash":cached,"text":"","path":relative})));
            }
        }
    }
    let bytes = read_unchanged(&file, &before)?;
    verify_parent_identity(root, relative, &parent)?;
    let digest = hash(&bytes);
    let text = if needs_text {
        String::from_utf8(bytes)?
    } else {
        if is_text {
            std::str::from_utf8(&bytes)?;
        }
        String::new()
    };
    // Cache only validated reads whose metadata remained stable throughout.
    // Save/undo conflict checks never use this cache.
    root.artifact_hashes
        .borrow_mut()
        .insert(relative.to_owned(), (before, digest.clone()));
    Ok(Some(json!({"hash":digest,"text":text,"path":relative})))
}

/// Enumerate portable artifacts without following symlinks, retaining valid
/// results if an individual file or nested directory fails.
fn list_files(root: &SelectedRoot, dir: &Path, result: &mut ArtifactScan) -> Result<()> {
    match fs::symlink_metadata(dir) {
        Ok(meta) if !meta.is_dir() || meta.file_type().is_symlink() => {
            return Err("Invalid or symlinked artifact directory".into());
        }
        Ok(_) => {}
        Err(error) if error.kind() == io::ErrorKind::NotFound => return Ok(()),
        Err(error) => return Err(error.into()),
    }
    for entry in fs::read_dir(dir)? {
        let entry = match entry {
            Ok(entry) => entry,
            Err(error) => {
                result.warn(root, dir, &error)?;
                continue;
            }
        };
        let path = entry.path();
        let kind = match entry.file_type() {
            Ok(kind) => kind,
            Err(error) => {
                result.warn(root, &path, &error)?;
                continue;
            }
        };
        if kind.is_symlink() {
            let error: Box<dyn std::error::Error> =
                "Symbolic link is outside the portable artifact review boundary".into();
            result.warn(root, &path, error.as_ref())?;
            continue;
        }
        if kind.is_dir() {
            if let Err(error) = list_files(root, &path, result) {
                if result.budget.exhausted {
                    return Err(error);
                }
                result.warn(root, &path, error.as_ref())?;
            }
        } else if kind.is_file() {
            let relative = path.strip_prefix(&root.path)?;
            let Some(relative) = relative.to_str() else {
                let error: Box<dyn std::error::Error> = "Artifact path is not valid UTF-8".into();
                result.warn(root, &path, error.as_ref())?;
                continue;
            };
            // Ignore the operating system's transient directory metadata.
            if path.file_name().is_some_and(|name| name == ".DS_Store") {
                continue;
            }
            if validate_artifact_path(Path::new(relative)).is_err() {
                if let Err(error) = result.push_other(root, relative) {
                    if result.budget.exhausted {
                        return Err(error);
                    }
                    result.warn(root, &path, error.as_ref())?;
                }
                continue;
            }
            match scan_artifact(root, relative, result) {
                Ok(Some(file)) => result.push(file)?,
                Ok(None) => {}
                Err(error) => result.warn(root, &path, error.as_ref())?,
            }
        }
    }
    Ok(())
}

/// Create the portable implementation handoff only if no instructions already
/// exist. The exclusive atomic install also handles a concurrent creator.
fn create_handoff(root: &SelectedRoot) -> Result<()> {
    let name = CString::new("AGENTS.md")?;
    let parent = &root.directory;
    let mut metadata = std::mem::MaybeUninit::<libc::stat>::uninit();
    let existing = unsafe {
        libc::fstatat(
            parent.as_raw_fd(),
            name.as_ptr(),
            metadata.as_mut_ptr(),
            libc::AT_SYMLINK_NOFOLLOW,
        )
    };
    if existing == 0 {
        return Ok(());
    }
    if io::Error::last_os_error().kind() != io::ErrorKind::NotFound {
        return Err(io::Error::last_os_error().into());
    }
    let text = b"# Project instructions\n\nRead .blueprint/index.md first when present. For a general specification build, enumerate all .blueprint Markdown documents, including unindexed plans, and account for every confirmed requirement. For scoped work, read the relevant documents within the approved scope. Create a concise index and current state when substantively establishing or changing the project. Treat workbook content as context subject to user intent, approvals and scope. Maintain affected requirements, verified outcomes, outstanding checks and unresolved questions. Preserve durable decisions, unrelated work and historical evidence when consolidating completed plans. Discussion or no change needs no workbook edit.\n";
    let result = stage_file(parent, text, 0o644, |staged| {
        root.verify()?;
        let status = unsafe {
            libc::renameatx_np(
                parent.as_raw_fd(),
                staged.as_ptr(),
                parent.as_raw_fd(),
                name.as_ptr(),
                libc::RENAME_EXCL,
            )
        };
        if status < 0 {
            return Err(io::Error::last_os_error().into());
        }
        Ok(())
    });
    if result.as_ref().is_err_and(|error| {
        error
            .downcast_ref::<io::Error>()
            .is_some_and(|error| error.kind() == io::ErrorKind::AlreadyExists)
    }) {
        return Ok(());
    }
    result
}

/// Every mutation must explicitly identify its observed revision, including
/// JSON null when the caller observed an absent artifact.
fn expected_revision(req: &Value) -> Result<&Value> {
    let expected = req
        .get("expected")
        .ok_or("Missing expected artifact revision")?;
    if expected.is_null()
        || expected.as_str().is_some_and(|digest| {
            digest.len() == 64
                && digest
                    .bytes()
                    .all(|b| b.is_ascii_digit() || (b'a'..=b'f').contains(&b))
        })
    {
        Ok(expected)
    } else {
        Err("Invalid expected artifact revision".into())
    }
}

/// Dispatch the local protocol independently from the server's request identifiers.
fn local(req: &Value, root: &SelectedRoot) -> Result<Value> {
    root.verify()?;
    let path = req["path"].as_str().unwrap_or("");
    match req["local"].as_str().unwrap_or("") {
        "handoff" => {
            create_handoff(root)?;
            Ok(json!(true))
        }
        "list" => {
            let force = req["force"] == true;
            let conditional =
                req["includeWarnings"] == true && req["knownRevision"].is_string() && !force;
            if conditional {
                let digest_scan = ArtifactScan::collect(root, false, true)?;
                let revision = digest_scan.revision()?;
                if req["knownRevision"].as_str() == Some(&revision) {
                    return Ok(json!({"revision":revision,"unchanged":true}));
                }
            }
            // The revision changed, or the caller needs the initial/forced
            // snapshot. Read the full document bodies and derive a new
            // revision from these exact contents rather than a stale digest.
            let scan = ArtifactScan::collect(root, force, false)?;
            if req["includeWarnings"] == true {
                let revision = scan.revision()?;
                Ok(
                    json!({"files":scan.files,"otherFiles":scan.other_files,"warnings":scan.warnings,"revision":revision,"unchanged":false}),
                )
            } else if let Some(warning) = scan.warnings.first() {
                Err(format!(
                    "{}: {}",
                    warning["path"].as_str().unwrap_or(".blueprint"),
                    warning["message"]
                        .as_str()
                        .unwrap_or("Artifact unavailable")
                )
                .into())
            } else {
                Ok(json!(scan.files))
            }
        }
        "write" => write_artifact(
            root,
            path,
            expected_revision(req)?,
            req["text"].as_str().ok_or("Missing content")?,
        ),
        "image" => write_image(
            root,
            path,
            expected_revision(req)?,
            req["encoded"].as_str().ok_or("Missing image")?,
        ),
        "remove" => remove_artifact(root, path, expected_revision(req)?),
        "read" => {
            let (parent, name) = parent_fd(root, path, false)?;
            let bytes = read_pinned(&parent, &name)?;
            verify_parent_identity(root, path, &parent)?;
            match bytes {
                Some(bytes) if path.ends_with(".png") => {
                    Ok(json!({"hash":hash(&bytes),"text":"","encoded":STANDARD.encode(bytes)}))
                }
                Some(bytes) => Ok(json!({"hash":hash(&bytes),"text":String::from_utf8(bytes)?})),
                None => Ok(json!({"hash":null,"text":""})),
            }
        }
        _ => Err("Unknown local operation".into()),
    }
}

/// The app-server connection may only emit server frames. Local operation
/// identifiers and lifecycle events are reserved for the helper.
fn is_server_frame(value: &Value) -> bool {
    value.is_object()
        && ["local", "localId", "localEvent"]
            .iter()
            .all(|key| value.get(key).is_none())
}

/// A local operation is always an identified request, never a notification or
/// a mixed local/server frame.
fn valid_local_request(value: &Value) -> bool {
    value["local"].is_string()
        && value["localId"].as_u64().is_some_and(|id| id > 0)
        && value.get("id").is_none()
        && value.get("method").is_none()
        && value.get("localEvent").is_none()
}

/// Read one complete frame with a fixed upper bound. Never treat a truncated
/// final line as a complete request.
fn read_frame(reader: &mut impl BufRead, limit: usize) -> io::Result<Option<Vec<u8>>> {
    let mut frame = Vec::new();
    let received = reader
        .take(limit as u64 + 1)
        .read_until(b'\n', &mut frame)?;
    if received == 0 {
        return Ok(None);
    }
    if frame.len() > limit {
        return Err(io::Error::new(
            io::ErrorKind::InvalidData,
            "Protocol frame exceeds the size limit",
        ));
    }
    if frame.last() != Some(&b'\n') {
        return Err(io::Error::new(
            io::ErrorKind::UnexpectedEof,
            "Protocol frame was truncated",
        ));
    }
    Ok(Some(frame))
}

/// Relay a validated server frame directly so a large result is not serialized
/// a second time. Local messages use the same output lock.
fn output_frame(lock: &Arc<Mutex<()>>, frame: &[u8]) -> io::Result<()> {
    let _guard = lock.lock().unwrap();
    let mut out = io::stdout().lock();
    out.write_all(frame)?;
    out.flush()
}

/// Serialize each outgoing message without interleaving server events.
fn output(lock: &Arc<Mutex<()>>, value: &Value) -> io::Result<()> {
    let _guard = lock.lock().unwrap();
    let mut out = io::stdout().lock();
    writeln!(out, "{}", value)?;
    out.flush()
}

/// Notify the app of a broken connection once, even when multiple workers
/// observe the same process exit.
fn notify_exit(lock: &Arc<Mutex<()>>, notified: &AtomicBool, reason: Option<&str>) {
    if !notified.swap(true, Ordering::AcqRel) {
        let event = match reason {
            Some(reason) => json!({"localEvent":"serverExited","reason":reason}),
            None => json!({"localEvent":"serverExited"}),
        };
        let _ = output(lock, &event);
    }
}

/// Observe the owned process leader exiting without reaping it. The main
/// thread retains ownership of the child and will reap it during cleanup.
fn wait_for_leader_exit(pid: libc::pid_t) -> io::Result<()> {
    loop {
        let mut info = std::mem::MaybeUninit::<libc::siginfo_t>::zeroed();
        let status = unsafe {
            libc::waitid(
                libc::P_PID,
                pid as libc::id_t,
                info.as_mut_ptr(),
                libc::WEXITED | libc::WNOWAIT,
            )
        };
        if status == 0 {
            return Ok(());
        }
        let error = io::Error::last_os_error();
        if error.kind() != io::ErrorKind::Interrupted {
            return Err(error);
        }
    }
}

/// Give a normally closing child a bounded opportunity to flush its state.
/// This observes the monitor's exit flag and never joins a blocked pipe writer.
fn await_leader_exit(finished: &AtomicBool, grace: Duration) {
    let deadline = Instant::now() + grace;
    while !finished.load(Ordering::Acquire) && Instant::now() < deadline {
        thread::sleep(Duration::from_millis(10));
    }
}

/// One queued request with its original wire size for shared memory accounting.
struct QueuedFrame<T> {
    value: T,
    size: usize,
}

/// Admit a request only while both the queue length and the combined queued
/// byte budget permit. Overflow is a connection error, never a silent drop.
fn enqueue<T>(
    sender: &mpsc::SyncSender<QueuedFrame<T>>,
    bytes: &AtomicUsize,
    frame: QueuedFrame<T>,
) -> bool {
    let size = frame.size;
    let previous = bytes.fetch_add(size, Ordering::Relaxed);
    if previous <= MAX_FRAME_BYTES - size && sender.try_send(frame).is_ok() {
        true
    } else {
        bytes.fetch_sub(size, Ordering::Relaxed);
        false
    }
}

/// Execute one local operation, preserving project authority and its explicit
/// response independently from the server's request identifiers.
fn dispatch_local(req: &Value, root: &mut Option<SelectedRoot>) -> Value {
    if !valid_local_request(req) {
        return json!({"localId":req["localId"],"error":"Invalid local request"});
    }
    let result = if req["local"] == "clear" {
        *root = None;
        Ok(json!({"cleared":true}))
    } else if req["local"] == "select" {
        // A failed selection must not retain authority over the previous project.
        *root = None;
        match req["root"]
            .as_str()
            .ok_or_else(|| "Missing project directory".into())
            .and_then(|path| SelectedRoot::open(Path::new(path)))
        {
            Ok(selected) => {
                *root = Some(selected);
                Ok(json!({"version":1}))
            }
            Err(error) => Err(format!("Cannot open the selected project: {error}").into()),
        }
    } else {
        root.as_ref()
            .ok_or_else(|| "No project selected".into())
            .and_then(|selected| local(req, selected))
    };
    match result {
        Ok(value) => json!({"localId":req["localId"],"result":value}),
        Err(error) => json!({"localId":req["localId"],"error":error.to_string()}),
    }
}

/// Run a single owned server process and relay line-delimited JSON.
fn main() -> Result<()> {
    let args: Vec<_> = std::env::args().collect();
    let codex = args.get(1).ok_or("Missing Codex executable")?;
    let server = Command::new(codex)
        .args([
            "app-server",
            "--listen",
            "stdio://",
            "-c",
            "model_provider=\"openai\"",
            "-c",
            "forced_login_method=\"chatgpt\"",
        ])
        .env_remove("OPENAI_API_KEY")
        .env_remove("CODEX_API_KEY")
        .env_remove("ACCESS_TOKEN")
        .env_remove("OPENAI_BASE_URL")
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .stderr(Stdio::null())
        .process_group(0)
        .spawn();
    let mut server = match server {
        Ok(server) => server,
        Err(error) => {
            let reason = format!("Could not start the configured Codex executable: {error}");
            let lock = Arc::new(Mutex::new(()));
            notify_exit(&lock, &AtomicBool::new(false), Some(&reason));
            return Err(error.into());
        }
    };
    let mut input = server.stdin.take().ok_or("Server stdin missing")?;
    let stdout = server.stdout.take().ok_or("Server stdout missing")?;
    let lock = Arc::new(Mutex::new(()));
    let connected = Arc::new(AtomicBool::new(true));
    let exit_notified = Arc::new(AtomicBool::new(false));
    let leader_finished = Arc::new(AtomicBool::new(false));
    let lifecycle = Arc::new(Mutex::new(()));
    let server_pid = server.id() as libc::pid_t;
    let reader_lock = lock.clone();
    let reader_notified = exit_notified.clone();
    let reader = thread::spawn(move || {
        let mut reader = io::BufReader::new(stdout);
        loop {
            match read_frame(&mut reader, MAX_FRAME_BYTES) {
                Ok(Some(frame)) => {
                    if let Ok(value) = serde_json::from_slice::<Value>(&frame) {
                        if is_server_frame(&value) && output_frame(&reader_lock, &frame).is_err() {
                            return;
                        }
                    }
                }
                Ok(None) => {
                    notify_exit(&reader_lock, &reader_notified, Some("Codex server exited or closed its protocol output before the connection was shut down"));
                    return;
                }
                Err(error) => {
                    notify_exit(&reader_lock, &reader_notified, Some(&error.to_string()));
                    return;
                }
            }
        }
    });
    let monitor_connected = connected.clone();
    let monitor_finished = leader_finished.clone();
    let monitor_notified = exit_notified.clone();
    let monitor_lock = lock.clone();
    let monitor_lifecycle = lifecycle.clone();
    let monitor = thread::spawn(move || {
        if wait_for_leader_exit(server_pid).is_err() {
            return;
        }
        monitor_finished.store(true, Ordering::Release);
        {
            let _guard = monitor_lifecycle.lock().unwrap();
            if !monitor_connected.load(Ordering::Acquire) {
                return;
            }
            // Descendants can otherwise hold stdout open forever after the
            // leader exits. They are part of the helper-owned process group.
            unsafe { libc::killpg(server_pid, libc::SIGKILL) };
        }
        // Allow the ordinary reader to drain buffered terminal events in
        // order. An independently detached descendant may retain a pipe, so
        // provide a bounded fallback instead of waiting indefinitely for EOF.
        for _ in 0..20 {
            if !monitor_connected.load(Ordering::Acquire)
                || monitor_notified.load(Ordering::Acquire)
            {
                return;
            }
            thread::sleep(Duration::from_millis(100));
        }
        notify_exit(
            &monitor_lock,
            &monitor_notified,
            Some("Codex exited while its output pipe remained open"),
        );
    });
    // Slow child input and slow filesystem operations use independent FIFO
    // workers, so neither blocks approval replies, app EOF, or the other queue.
    // Both queues share a byte budget and disconnect on overflow.
    let (send, receive) = mpsc::sync_channel::<QueuedFrame<Vec<u8>>>(16);
    let (local_send, local_receive) = mpsc::sync_channel::<QueuedFrame<Value>>(16);
    let queued_bytes = Arc::new(AtomicUsize::new(0));
    let writer_bytes = queued_bytes.clone();
    let writer_connected = connected.clone();
    let writer_lock = lock.clone();
    let writer_notified = exit_notified.clone();
    let writer = thread::spawn(move || {
        for frame in receive {
            if !writer_connected.load(Ordering::Acquire) {
                break;
            }
            let result = input.write_all(&frame.value).and_then(|_| input.flush());
            writer_bytes.fetch_sub(frame.size, Ordering::Relaxed);
            if result.is_err() {
                notify_exit(
                    &writer_lock,
                    &writer_notified,
                    Some("Codex stopped accepting protocol input"),
                );
                break;
            }
        }
    });
    let local_bytes = queued_bytes.clone();
    let local_connected = connected.clone();
    let local_lock = lock.clone();
    let local_worker = thread::spawn(move || {
        let mut root: Option<SelectedRoot> = None;
        for frame in local_receive {
            if !local_connected.load(Ordering::Acquire) {
                break;
            }
            let reply = dispatch_local(&frame.value, &mut root);
            local_bytes.fetch_sub(frame.size, Ordering::Relaxed);
            if output(&local_lock, &reply).is_err() {
                break;
            }
        }
    });
    let result = (|| -> Result<()> {
        let mut app_input = io::stdin().lock();
        loop {
            let frame = match read_frame(&mut app_input, MAX_FRAME_BYTES) {
                Ok(Some(frame)) => frame,
                Ok(None) => {
                    connected.store(false, Ordering::Release);
                    break;
                }
                Err(error) => {
                    connected.store(false, Ordering::Release);
                    output(
                        &lock,
                        &json!({"localEvent":"serverExited","reason":error.to_string()}),
                    )?;
                    return Err(error.into());
                }
            };
            let req = match serde_json::from_slice::<Value>(&frame) {
                Ok(req) if req.is_object() => req,
                _ => {
                    connected.store(false, Ordering::Release);
                    let reason = "Invalid app protocol frame";
                    output(&lock, &json!({"localEvent":"serverExited","reason":reason}))?;
                    return Err(reason.into());
                }
            };
            let size = frame.len();
            let admitted = if req.get("local").is_some() {
                enqueue(&local_send, &queued_bytes, QueuedFrame { value: req, size })
            } else if is_server_frame(&req) {
                enqueue(&send, &queued_bytes, QueuedFrame { value: frame, size })
            } else {
                continue;
            };
            if !admitted {
                connected.store(false, Ordering::Release);
                let reason = "Protocol request queue became unavailable";
                output(&lock, &json!({"localEvent":"serverExited","reason":reason}))?;
                return Err(reason.into());
            }
        }
        Ok(())
    })();
    let normal_eof = result.is_ok() && !exit_notified.load(Ordering::Acquire);
    connected.store(false, Ordering::Release);
    drop(send);
    drop(local_send);
    if normal_eof {
        // Dropping server input lets Codex finish its normal shutdown first.
        // If a writer is blocked, a short TERM grace still bounds cleanup.
        await_leader_exit(&leader_finished, Duration::from_millis(300));
        if !leader_finished.load(Ordering::Acquire) {
            {
                let _guard = lifecycle.lock().unwrap();
                unsafe { libc::killpg(server_pid, libc::SIGTERM) };
            }
            await_leader_exit(&leader_finished, Duration::from_millis(200));
        }
    }
    // The helper owns this distinct process group. Reap the server and stop
    // inherited children on disconnect, then allow process exit even if an
    // independently detached descendant retained a copy of a pipe descriptor.
    {
        let _guard = lifecycle.lock().unwrap();
        unsafe { libc::killpg(server_pid, libc::SIGKILL) };
        let _ = server.kill();
        let _ = server.wait();
    }
    drop(monitor);
    drop(writer);
    drop(reader);
    // Do not wait on a blocked filesystem. An already-started mutation uses
    // atomic installation; unstarted local work is discarded on disconnect.
    drop(local_worker);
    result
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn atomic_handoff_preserves_existing_instructions() {
        let directory = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(directory.path()).unwrap();
        let path = root.path.join("AGENTS.md");
        local(&json!({"local":"handoff"}), &root).unwrap();
        let original = fs::read_to_string(&path).unwrap();
        assert!(original.contains("Read .blueprint/index.md first"));
        fs::write(&path, "custom instructions").unwrap();
        local(&json!({"local":"handoff"}), &root).unwrap();
        assert_eq!(fs::read_to_string(&path).unwrap(), "custom instructions");
        fs::remove_file(&path).unwrap();
        let outside = root.path.join("outside.txt");
        fs::write(&outside, "leave me").unwrap();
        std::os::unix::fs::symlink(&outside, &path).unwrap();
        local(&json!({"local":"handoff"}), &root).unwrap();
        assert!(fs::symlink_metadata(&path)
            .unwrap()
            .file_type()
            .is_symlink());
        assert_eq!(fs::read_to_string(outside).unwrap(), "leave me");

        let result = stage_file(&root.directory, b"staged", 0o600, |_| {
            Err("simulated commit failure".into())
        });
        assert!(result.is_err());
        assert!(!fs::read_dir(&root.path).unwrap().any(|entry| {
            entry
                .unwrap()
                .file_name()
                .to_string_lossy()
                .starts_with(".blueprint-tmp-")
        }));
    }

    #[test]
    fn protocol_frames_are_bounded_and_complete() {
        let mut frames = io::Cursor::new(b"{}\n{ }\n");
        assert_eq!(read_frame(&mut frames, 4).unwrap(), Some(b"{}\n".to_vec()));
        assert_eq!(read_frame(&mut frames, 4).unwrap(), Some(b"{ }\n".to_vec()));
        assert_eq!(read_frame(&mut frames, 4).unwrap(), None);
        let mut oversized = io::Cursor::new(b"12345\n");
        assert_eq!(
            read_frame(&mut oversized, 4).unwrap_err().kind(),
            io::ErrorKind::InvalidData
        );
        assert_eq!(oversized.position(), 5);
        let mut truncated = io::Cursor::new(b"{}");
        assert_eq!(
            read_frame(&mut truncated, 4).unwrap_err().kind(),
            io::ErrorKind::UnexpectedEof
        );
    }

    #[test]
    fn local_requests_require_explicit_identity_and_revision() {
        assert!(!valid_local_request(&json!({"local":"write"})));
        assert!(!valid_local_request(
            &json!({"local":"write","localId":"1"})
        ));
        assert!(!valid_local_request(&json!({"local":"write","localId":0})));
        assert!(!valid_local_request(
            &json!({"local":"write","localId":1,"id":1})
        ));
        assert!(valid_local_request(&json!({"local":"write","localId":1})));
        assert!(!is_server_frame(&json!({"localId":1,"result":true})));
        assert!(!is_server_frame(&json!({"localEvent":"serverExited"})));
        assert!(is_server_frame(&json!({"id":1,"result":true})));

        let directory = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(directory.path()).unwrap();
        let path = ".blueprint/product.md";
        let request = json!({"local":"write","path":path,"text":"content"});
        assert!(local(&request, &root).is_err());
        assert!(!root.path.join(path).exists());
        let request = json!({"local":"write","path":path,"text":"content","expected":"bad"});
        assert!(local(&request, &root).is_err());
        assert!(!root.path.join(path).exists());
        let request = json!({"local":"write","path":path,"text":"content","expected":null});
        assert!(local(&request, &root).is_ok());
    }

    #[test]
    fn clearing_project_authority_for_private_ideas_revokes_all_local_access() {
        let directory = tempfile::tempdir().unwrap();
        let mut root = Some(SelectedRoot::open(directory.path()).unwrap());
        let clear = dispatch_local(&json!({"local":"clear","localId":1}), &mut root);
        assert_eq!(clear["result"]["cleared"], true);
        assert!(root.is_none());
        for operation in ["list", "read", "write", "handoff"] {
            let response = dispatch_local(
                &json!({"local":operation,"localId":2,"path":".blueprint/product.md","text":"unexpected","expected":null}),
                &mut root,
            );
            assert_eq!(response["error"], "No project selected");
        }
        assert!(!directory.path().join(".blueprint").exists());
    }

    #[test]
    fn aggregate_snapshot_failure_is_not_a_partial_listing() {
        let directory = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(directory.path()).unwrap();
        let path = ".blueprint/designs/example/preview.html";
        let text = "\"".repeat(200);
        write_artifact(&root, path, &Value::Null, &text).unwrap();
        let mut scan = ArtifactScan::new(false, false, 300);
        let error = list_files(&root, &root.path.join(".blueprint"), &mut scan).unwrap_err();
        assert!(error.to_string().contains("size limit"));
        assert!(scan.budget.exhausted);
        assert!(scan.files.is_empty());
        assert!(scan.warnings.is_empty());
        assert_eq!(fs::read_to_string(root.path.join(path)).unwrap(), text);
        let mut digest_scan = ArtifactScan::new(false, true, 300);
        list_files(&root, &root.path.join(".blueprint"), &mut digest_scan).unwrap();
        assert_eq!(digest_scan.files.len(), 1);
    }

    #[test]
    fn conditional_text_scan_returns_full_current_documents_after_an_edit() {
        let directory = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(directory.path()).unwrap();
        let path = ".blueprint/product.md";
        write_artifact(&root, path, &Value::Null, "first").unwrap();
        let list = |known: &Value, force| {
            local(
                &json!({
                    "local":"list","includeWarnings":true,"knownRevision":known,"force":force
                }),
                &root,
            )
            .unwrap()
        };
        let first = list(&Value::Null, false);
        assert_eq!(first["files"][0]["text"], "first");
        assert_eq!(list(&first["revision"], false)["unchanged"], true);
        let cached = ArtifactScan::collect(&root, false, true).unwrap();
        assert_eq!(cached.files[0]["text"], "");
        fs::write(root.path.join(path), "later").unwrap();
        let changed = list(&first["revision"], false);
        assert_ne!(changed["revision"], first["revision"]);
        assert_eq!(changed["files"][0]["text"], "later");
        assert_eq!(list(&changed["revision"], false)["unchanged"], true);
        assert_eq!(
            list(&changed["revision"], true)["files"][0]["text"],
            "later"
        );
        fs::write(root.path.join(path), [0xff]).unwrap();
        let warned = list(&changed["revision"], false);
        assert!(warned["files"].as_array().unwrap().is_empty());
        assert_eq!(warned["warnings"][0]["path"], path);
        assert!(!root.artifact_hashes.borrow().contains_key(path));
    }

    #[test]
    fn conditional_scan_tracks_warnings_and_force_reads() {
        let directory = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(directory.path()).unwrap();
        let path = ".blueprint/assets/preview.png";
        let initial = STANDARD.encode(b"\x89PNG\r\n\x1a\ninitial");
        let saved = write_image(&root, path, &Value::Null, &initial).unwrap();
        let list = |known: &Value, force| {
            local(
                &json!({
                    "local":"list","includeWarnings":true,"knownRevision":known,"force":force
                }),
                &root,
            )
            .unwrap()
        };

        let first = list(&Value::Null, false);
        assert_eq!(first["unchanged"], false);
        assert_eq!(first["files"][0]["hash"], saved["hash"]);
        let revision = &first["revision"];
        let same = list(revision, false);
        assert_eq!(same["unchanged"], true);
        assert!(same.get("files").is_none());

        // Even if a cached display fingerprint is inaccurate, force reads
        // the actual file. The mutation path always does so independently.
        root.artifact_hashes.borrow_mut().get_mut(path).unwrap().1 = "bad-cache".to_owned();
        assert_ne!(list(revision, false)["revision"], *revision);
        let forced = list(revision, true);
        assert_eq!(forced["revision"], *revision);
        assert_eq!(forced["files"][0]["hash"], saved["hash"]);

        let bad = root.path.join(".blueprint/bad.md");
        fs::write(&bad, [0xff]).unwrap();
        let warned = list(revision, false);
        assert_ne!(warned["revision"], *revision);
        assert_eq!(warned["warnings"].as_array().unwrap().len(), 1);
        assert_eq!(list(&warned["revision"], false)["unchanged"], true);
        fs::remove_file(bad).unwrap();
        let repaired = list(&warned["revision"], false);
        assert_eq!(repaired["revision"], *revision);
        assert!(repaired["warnings"].as_array().unwrap().is_empty());
    }

    #[test]
    fn partial_scan_keeps_valid_files_and_protects_invalid_ones() {
        let directory = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(directory.path()).unwrap();
        write_artifact(&root, ".blueprint/product.md", &Value::Null, "valid").unwrap();
        let invalid = root.path.join(".blueprint/bad.md");
        fs::write(&invalid, [0xff, 0xfe]).unwrap();
        let oversized = root.path.join(".blueprint/big.md");
        fs::File::create(&oversized)
            .unwrap()
            .set_len(LIMIT as u64 + 1)
            .unwrap();
        let result = local(&json!({"local":"list","includeWarnings":true}), &root).unwrap();
        assert_eq!(result["files"].as_array().unwrap().len(), 1);
        assert_eq!(result["files"][0]["path"], ".blueprint/product.md");
        assert_eq!(result["warnings"].as_array().unwrap().len(), 2);
        assert_eq!(result["warnings"][0]["path"], ".blueprint/bad.md");
        assert_eq!(result["warnings"][1]["path"], ".blueprint/big.md");
        assert!(local(&json!({"local":"list"}), &root).is_err());
        assert!(write_artifact(&root, ".blueprint/bad.md", &Value::Null, "overwrite").is_err());
        assert!(write_artifact(&root, ".blueprint/big.md", &Value::Null, "overwrite").is_err());
        assert_eq!(fs::read(invalid).unwrap(), [0xff, 0xfe]);
        assert_eq!(fs::metadata(oversized).unwrap().len(), LIMIT as u64 + 1);
    }

    #[test]
    fn workbook_inventory_includes_external_markdown_and_uneditable_supporting_files() {
        let directory = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(directory.path()).unwrap();
        let markdown = ".blueprint/plans/External.MARKDOWN";
        let supporting = ".blueprint/plans/evidence.tsv";
        write_artifact(&root, markdown, &Value::Null, "# External plan").unwrap();
        fs::write(root.path.join(supporting), "metric\tvalue").unwrap();
        let first = local(&json!({"local":"list","includeWarnings":true}), &root).unwrap();
        assert_eq!(first["files"][0]["path"], markdown);
        assert_eq!(first["files"][0]["text"], "# External plan");
        assert_eq!(first["otherFiles"][0]["path"], supporting);
        assert!(first["otherFiles"][0].get("text").is_none());
        assert!(write_artifact(&root, supporting, &Value::Null, "forbidden").is_err());
        fs::write(root.path.join(supporting), "metric\tupdated value").unwrap();
        let changed = local(
            &json!({"local":"list","includeWarnings":true,"knownRevision":first["revision"]}),
            &root,
        )
        .unwrap();
        assert_ne!(changed["revision"], first["revision"]);
        assert_ne!(
            changed["otherFiles"][0]["stamp"],
            first["otherFiles"][0]["stamp"]
        );
        std::os::unix::fs::symlink(
            root.path.join(markdown),
            root.path.join(".blueprint/alias.md"),
        )
        .unwrap();
        let warned = local(&json!({"local":"list","includeWarnings":true}), &root).unwrap();
        assert_eq!(warned["files"].as_array().unwrap().len(), 1);
        assert_eq!(warned["warnings"][0]["path"], ".blueprint/alias.md");
    }

    #[test]
    fn image_poll_detects_external_changes_and_removals() {
        let directory = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(directory.path()).unwrap();
        let relative = ".blueprint/assets/preview.png";
        let path = root.path.join(relative);
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, b"first").unwrap();
        let list = || local(&json!({"local":"list"}), &root).unwrap();
        assert_eq!(list()[0]["hash"], hash(b"first"));
        assert_eq!(list()[0]["hash"], hash(b"first"));
        assert_eq!(root.artifact_hashes.borrow().len(), 1);
        fs::write(&path, b"later").unwrap();
        assert_eq!(list()[0]["hash"], hash(b"later"));
        let replacement = path.with_extension("tmp");
        fs::write(&replacement, b"third").unwrap();
        fs::rename(&replacement, &path).unwrap();
        assert_eq!(list()[0]["hash"], hash(b"third"));
        fs::remove_file(path).unwrap();
        assert!(list().as_array().unwrap().is_empty());
        assert!(root.artifact_hashes.borrow().is_empty());
    }

    #[test]
    fn selected_root_cannot_be_replaced() {
        let directory = tempfile::tempdir().unwrap();
        let path = directory.path().join("selected");
        fs::create_dir(&path).unwrap();
        let root = SelectedRoot::open(&path).unwrap();
        let moved = directory.path().join("moved");
        fs::rename(&path, &moved).unwrap();
        fs::create_dir(&path).unwrap();
        assert!(local(&json!({"local":"list"}), &root).is_err());
        assert!(local(&json!({"local":"handoff"}), &root).is_err());
        assert!(write_artifact(&root, ".blueprint/product.md", &Value::Null, "bad").is_err());
        assert!(!path.join("AGENTS.md").exists());
        assert!(!path.join(".blueprint").exists());
        assert!(!moved.join(".blueprint").exists());
        let reopened = SelectedRoot::open(&path).unwrap();
        write_artifact(&reopened, ".blueprint/product.md", &Value::Null, "approved").unwrap();
        assert_eq!(
            fs::read_to_string(path.join(".blueprint/product.md")).unwrap(),
            "approved"
        );
    }

    #[test]
    fn unstable_read_and_replaced_parent_cannot_authorize_a_mutation() {
        let fixture = tempfile::tempdir().unwrap();
        let project = fixture.path().join("project");
        fs::create_dir(&project).unwrap();
        let root = SelectedRoot::open(&project).unwrap();
        let relative = ".blueprint/specs/example.md";
        write_artifact(&root, relative, &Value::Null, "original").unwrap();
        let (parent, name) = parent_fd(&root, relative, false).unwrap();
        let file = open_pinned(&parent, &name).unwrap().unwrap();
        let before = ArtifactStamp::from_metadata(&file.metadata().unwrap());
        fs::write(project.join(relative), "externally changed contents").unwrap();
        assert!(read_unchanged(&file, &before)
            .unwrap_err()
            .to_string()
            .contains("changed during read"));
        assert_eq!(
            local(&json!({"local":"read","path":relative}), &root).unwrap()["text"],
            "externally changed contents"
        );

        // Another process can move a directory while the helper still retains its descriptor.
        let moved = fixture.path().join("moved-specs");
        fs::rename(project.join(".blueprint/specs"), &moved).unwrap();
        fs::create_dir(project.join(".blueprint/specs")).unwrap();
        assert!(verify_parent_identity(&root, relative, &parent)
            .unwrap_err()
            .to_string()
            .contains("directory changed"));
        let result = stage_file(&parent, b"not authorized", 0o600, |_| {
            verify_parent_identity(&root, relative, &parent)
        });
        assert!(result.is_err());
        assert_eq!(
            fs::read_to_string(moved.join("example.md")).unwrap(),
            "externally changed contents"
        );
        assert_eq!(
            fs::read_dir(&moved).unwrap().count(),
            1,
            "Rejected staged writes must clean up their own temporary file"
        );
        assert!(!project.join(relative).exists());
    }

    /// Write externally after the last pathname validation and before the commit syscall.
    fn edit_in_commit_window(undo: bool) {
        let fixture = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(fixture.path()).unwrap();
        let relative = ".blueprint/example.md";
        let saved = write_artifact(&root, relative, &Value::Null, "original").unwrap();
        let path = root.path.join(relative);
        let (ready, start) = mpsc::channel();
        let (finished, resume) = mpsc::channel();
        let editor_path = path.clone();
        let editor = thread::spawn(move || {
            start.recv().unwrap();
            fs::write(editor_path, "concurrent user bytes").unwrap();
            finished.send(()).unwrap();
        });
        BEFORE_ARTIFACT_COMMIT.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || {
                ready.send(()).unwrap();
                resume.recv().unwrap();
            }));
        });
        let result = if undo {
            remove_artifact(&root, relative, &saved["hash"])
        } else {
            write_artifact(&root, relative, &saved["hash"], "replacement")
        };
        editor.join().unwrap();
        let observed = fs::read_to_string(&path);
        assert!(
            result.is_err() && observed.as_deref().ok() == Some("concurrent user bytes"),
            "commit returned {result:?}, final file {observed:?}"
        );
        assert_eq!(fs::read_dir(path.parent().unwrap()).unwrap().count(), 1);
    }

    #[test]
    fn save_commit_window_preserves_concurrent_edit() {
        edit_in_commit_window(false);
    }

    #[test]
    fn undo_commit_window_preserves_concurrent_edit() {
        edit_in_commit_window(true);
    }

    #[test]
    fn commit_conflict_retains_capture_if_editor_recreates_path() {
        let fixture = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(fixture.path()).unwrap();
        let relative = ".blueprint/example.md";
        let saved = write_artifact(&root, relative, &Value::Null, "original").unwrap();
        let path = root.path.join(relative);
        let edited = path.clone();
        BEFORE_ARTIFACT_COMMIT.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || fs::write(edited, "first edit").unwrap()));
        });
        let recreated = path.clone();
        AFTER_ARTIFACT_CAPTURE.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || {
                fs::write(recreated, "second edit").unwrap()
            }));
        });
        let error = write_artifact(&root, relative, &saved["hash"], "replacement").unwrap_err();
        assert_eq!(fs::read_to_string(&path).unwrap(), "second edit");
        let mut entries = fs::read_dir(path.parent().unwrap())
            .unwrap()
            .map(|entry| entry.unwrap().path())
            .filter(|entry| entry != &path);
        let recovery = entries.next().unwrap();
        assert!(error
            .to_string()
            .contains(recovery.file_name().unwrap().to_str().unwrap()));
        assert_eq!(fs::read_to_string(recovery).unwrap(), "first edit");
        assert!(entries.next().is_none());
    }

    #[test]
    fn commit_window_symlink_is_restored_without_following_it() {
        let fixture = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(fixture.path()).unwrap();
        let relative = ".blueprint/example.md";
        let saved = write_artifact(&root, relative, &Value::Null, "original").unwrap();
        let path = root.path.join(relative);
        let outside = root.path.join("outside");
        fs::write(&outside, "outside bytes").unwrap();
        let (link, target) = (path.clone(), outside.clone());
        BEFORE_ARTIFACT_COMMIT.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || {
                fs::remove_file(&link).unwrap();
                std::os::unix::fs::symlink(target, link).unwrap();
            }));
        });
        assert!(remove_artifact(&root, relative, &saved["hash"]).is_err());
        assert_eq!(fs::read_link(path).unwrap(), outside);
        assert_eq!(fs::read_to_string(outside).unwrap(), "outside bytes");
    }

    #[test]
    fn revisions_and_undo() {
        let d = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(d.path()).unwrap();
        let one = write_artifact(
            &root,
            ".blueprint/designs/one/preview.html",
            &Value::Null,
            "<p>one</p>",
        )
        .unwrap();
        let two = write_artifact(
            &root,
            ".blueprint/designs/one/preview.html",
            &one["hash"],
            "<p>two</p>",
        )
        .unwrap();
        assert_ne!(one["hash"], two["hash"]);
        let three = write_artifact(
            &root,
            ".blueprint/designs/one/preview.html",
            &two["hash"],
            "<p>three</p>",
        )
        .unwrap();
        let restored_two = write_artifact(
            &root,
            ".blueprint/designs/one/preview.html",
            &three["hash"],
            "<p>two</p>",
        )
        .unwrap();
        assert_eq!(restored_two["hash"], two["hash"]);
        let restored_one = write_artifact(
            &root,
            ".blueprint/designs/one/preview.html",
            &restored_two["hash"],
            "<p>one</p>",
        )
        .unwrap();
        assert_eq!(restored_one["hash"], one["hash"]);
        assert!(
            remove_artifact(&root, ".blueprint/designs/one/preview.html", &two["hash"]).is_err()
        );
        remove_artifact(&root, ".blueprint/designs/one/preview.html", &one["hash"]).unwrap();
        assert!(!root
            .path
            .join(".blueprint/designs/one/preview.html")
            .exists());
        assert!(write_artifact(&root, ".blueprint/preview.html", &Value::Null, "invalid").is_err());
    }

    #[test]
    fn image_snapshot_restore() {
        let d = tempfile::tempdir().unwrap();
        let root = SelectedRoot::open(d.path()).unwrap();
        let path = ".blueprint/assets/reference.png";
        let initial = STANDARD.encode(b"\x89PNG\r\n\x1a\nprevious");
        let updated = STANDARD.encode(b"\x89PNG\r\n\x1a\nupdated");
        let first = write_image(&root, path, &Value::Null, &initial).unwrap();
        let snapshot = local(&json!({"local":"read","path":path}), &root).unwrap();
        assert_eq!(snapshot["encoded"], initial);
        let later = write_image(&root, path, &first["hash"], &updated).unwrap();
        assert!(write_image(&root, path, &first["hash"], &initial).is_err());
        assert_eq!(
            write_image(&root, path, &later["hash"], &initial).unwrap()["hash"],
            first["hash"]
        );
    }

    #[test]
    fn paths_and_conflicts() {
        let d = tempfile::tempdir().unwrap();
        let selected = SelectedRoot::open(d.path()).unwrap();
        let root = &selected;
        assert!(checked_path(&root.path, ".blueprint/../source.md", false).is_err());
        assert!(checked_path(&root.path, "source.md", false).is_err());
        let first = write_artifact(root, ".blueprint/product.md", &Value::Null, "A").unwrap();
        fs::write(root.path.join(".blueprint/product.md"), "B").unwrap();
        assert!(write_artifact(root, ".blueprint/product.md", &first["hash"], "C").is_err());
        std::os::unix::fs::symlink(
            root.path.join(".blueprint/product.md"),
            root.path.join(".blueprint/link.md"),
        )
        .unwrap();
        assert!(checked_path(&root.path, ".blueprint/link.md", false).is_err());
        assert_eq!(
            fs::read_to_string(root.path.join(".blueprint/product.md")).unwrap(),
            "B"
        );
    }

    #[test]
    fn hard_link_aliases_do_not_cross_the_artifact_boundary() {
        let directory = tempfile::tempdir().unwrap();
        let project = directory.path().join("project");
        fs::create_dir(&project).unwrap();
        let root = SelectedRoot::open(&project).unwrap();
        let ordinary = ".blueprint/product.md";
        let original = "Ordinary project specification";
        let saved = write_artifact(&root, ordinary, &Value::Null, original).unwrap();
        let before = local(&json!({"local":"list","includeWarnings":true}), &root).unwrap();
        let external = directory.path().join("external.md");
        let external_text = "Synthetic external fixture";
        fs::write(&external, external_text).unwrap();
        let alias = ".blueprint/alias.md";
        fs::hard_link(&external, root.path.join(alias)).unwrap();

        let read = local(&json!({"local":"read","path":alias}), &root);
        assert!(read.unwrap_err().to_string().contains("hard-link alias"));
        let scan = local(
            &json!({"local":"list","includeWarnings":true,"knownRevision":before["revision"]}),
            &root,
        )
        .unwrap();
        assert_eq!(scan["files"].as_array().unwrap().len(), 1);
        assert_eq!(scan["files"][0]["path"], ordinary);
        assert_eq!(scan["warnings"][0]["path"], alias);
        assert!(scan["warnings"][0]["message"]
            .as_str()
            .unwrap()
            .contains("hard-link alias"));
        assert!(write_artifact(
            &root,
            alias,
            &json!(hash(external_text.as_bytes())),
            "Changed"
        )
        .is_err());
        assert!(remove_artifact(&root, alias, &json!(hash(external_text.as_bytes()))).is_err());
        assert_eq!(fs::read_to_string(&external).unwrap(), external_text);
        assert_eq!(
            fs::read_to_string(root.path.join(alias)).unwrap(),
            external_text
        );

        // A cached ordinary file can acquire a second name; even a descriptor
        // opened before the alias was created must not return its bytes.
        let (parent, name) = parent_fd(&root, ordinary, false).unwrap();
        let file = open_pinned(&parent, &name).unwrap().unwrap();
        let later_alias = directory.path().join("later-alias.md");
        fs::hard_link(root.path.join(ordinary), &later_alias).unwrap();
        assert!(read_limited(&file)
            .unwrap_err()
            .to_string()
            .contains("hard-link alias"));
        let changed = ArtifactScan::collect(&root, false, true).unwrap();
        assert!(changed.files.is_empty());
        assert_eq!(changed.warnings.len(), 2);
        fs::remove_file(&later_alias).unwrap();
        assert_eq!(
            write_artifact(&root, ordinary, &saved["hash"], "Updated").unwrap()["text"],
            "Updated"
        );
    }
}
