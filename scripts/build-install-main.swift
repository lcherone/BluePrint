import Foundation

/// Execute the exact target snapshot recorded in a reviewed task.
@main struct BuildInstallCommand {
    static func main() {
        do {
            let arguments = CommandLine.arguments
            if arguments.count == 5, arguments[1] == "--publish-bundle",
               ["new", "replace"].contains(arguments[2]),
               arguments[3].hasPrefix("/"), arguments[4].hasPrefix("/") {
                try BuildInstallWorkflow.publishBundle(
                    from: URL(fileURLWithPath: arguments[3]), to: URL(fileURLWithPath: arguments[4]),
                    replacing: arguments[2] == "replace"
                )
                return
            }
            guard arguments.count == 3, arguments[1].hasPrefix("/"),
                  let snapshot = Data(base64Encoded: arguments[2]) else {
                throw BuildInstallWorkflow.Failure("A reviewed project root and target snapshot are required.")
            }
            let target = try JSONDecoder().decode(BuildInstallTarget.self, from: snapshot)
            let result = try BuildInstallWorkflow.run(target, in: URL(fileURLWithPath: arguments[1], isDirectory: true))
            print(result)
        } catch {
            FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8))
            Foundation.exit(1)
        }
    }
}
