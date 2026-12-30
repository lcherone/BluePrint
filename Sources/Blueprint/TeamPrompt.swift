import Foundation

/// Shared effort and verification guidance for development handoffs and improvement routines.
enum DevelopmentWorkPolicy {
    static let instructions = """
    Implementation-first verification policy: For implementation tasks, aim for roughly 70% of effort on delivering changes, 10% on discovery, 15% on verification and 5% on reporting. These are flexible targets, not quotas or limits on necessary checks. Follow explicit user requests and repository requirements; increase verification for security, data integrity, shared contracts and other high-risk changes. Prefer existing tests and add new ones when requested, required or needed to cover a real regression. Batch related changes before rebuilding or exercising the product. Run the smallest checks that establish the affected behavior, and reserve broader regression runs for cross-cutting integration or release milestones. Reuse passing evidence while the relevant code and environment remain unchanged. Assign one owner for shared checks; specialists should share their results and avoid duplicate verification. After sufficient checks pass, move to the next implementation task. During timed routines, spend the remaining time on meaningful changes; repeated passing checks, screenshots and reports alone are not new implementation progress. Explicit review, research and testing tasks may devote their effort to their requested outcome.
    """
}

/// Disciplines available to a project's improvement team, with distinct implementation responsibilities.
enum TeamDiscipline: String, CaseIterable, Codable, Identifiable {
    case reliability, architecture, performance, security, functionality, testing
    case experience, visualDesign, accessibility, branding, documentation, readmeShowcase, release

    var id: String { rawValue }

    var name: String {
        switch self {
        case .reliability: return "Bugs & reliability"
        case .architecture: return "Code quality & architecture"
        case .performance: return "Performance & efficiency"
        case .security: return "Security & defensive design"
        case .functionality: return "Features & functionality"
        case .testing: return "Automated testing & quality"
        case .experience: return "User experience & exploration"
        case .visualDesign: return "Visual design & polish"
        case .accessibility: return "Accessibility & inclusion"
        case .branding: return "Branding & product copy"
        case .documentation: return "Documentation & presentation"
        case .readmeShowcase: return "README & GitHub showcase"
        case .release: return "Git, tooling & releases"
        }
    }

    var responsibility: String {
        switch self {
        case .reliability: return "Reproduce defects, crashes, race conditions, invalid states and error-recovery failures. Trace root causes, implement targeted fixes and verify realistic success and failure paths."
        case .architecture: return "Work as a principal engineer in the actual language and framework. Improve correctness, maintainability and resource ownership; remove demonstrated unnecessary complexity while preserving contracts and existing integrations."
        case .performance: return "Measure real bottlenecks, latency, memory, startup and rendering performance. Implement focused optimizations with comparable before/after measurements."
        case .security: return "Review trust boundaries, authorization, input handling, data protection and dependency risks. Reproduce and fix defensive findings in safe local fixtures; verify the repaired boundaries."
        case .functionality: return "Discover missing or incomplete user journeys and implement useful, coherent functionality aligned with the product's approved purpose. Prefer complete workflows over speculative features."
        case .testing: return "Own shared verification when delegated. Reuse existing tests, add targeted coverage only for required or demonstrated gaps, and fix real failures. Share results so other specialists avoid duplicate checks."
        case .experience: return "Use the actual running application as a first-time and experienced user. Exercise onboarding, navigation, forms, settings, interruption and recovery; implement improvements that remove friction and clarify feedback."
        case .visualDesign: return "Inspect real screenshots across relevant screen sizes and states. Refine hierarchy, typography, spacing, alignment, contrast, layouts, components and visual cohesion. Rebuild and compare authentic before/after screenshots."
        case .accessibility: return "Exercise keyboard navigation, focus, accessible names, readable contrast, assistive technologies and reduced-motion behavior where supported. Implement fixes and verify actual accessibility behavior."
        case .branding: return "Apply the brand-identity skill below as a dedicated creative identity specialist. Create original logos, wordmarks, application icons, generated imagery, promotional artwork and reusable brand guidelines for the actual product. Improve product copy and integrate verified assets across authorized brand surfaces. Coordinate master artwork with the README and visual-design specialists."
        case .documentation: return "Keep the README accurate and improve setup, usage, developer guidance and relevant technical documentation. Coordinate comprehensive product-showcase redesign with the README specialist when enabled. Keep claims aligned with implemented and verified functionality."
        case .readmeShowcase: return "Apply the comprehensive-readme skill below as a dedicated product presentation specialist. Produce a polished, benefit-led GitHub README, original cohesive assets, authentic product evidence, verified quick start and supporting documentation. Share asset ownership with branding and other documentation specialists."
        case .release: return "Improve demonstrated development, build, test and release workflow issues. Inspect Git conventions, worktree ownership, dependency order and integration checks. Preserve user changes and respect authorized branches and deployment boundaries."
        }
    }

    var group: String {
        switch self {
        case .reliability, .architecture, .performance, .security, .functionality, .testing: return "Engineering"
        case .experience, .visualDesign, .accessibility: return "Product experience"
        case .branding, .documentation, .readmeShowcase, .release: return "Presentation & delivery"
        }
    }
}

/// Editable profiles that set relative effort; verification and integration remain required regardless of the profile.
enum TeamPreset: String, CaseIterable, Identifiable {
    case balanced = "Balanced product"
    case bugs = "Bug hunt"
    case visual = "Design & UX polish"
    case branding = "Branding only"
    case performance = "Performance"
    case features = "Feature development"
    case documentation = "Documentation only"
    case readmeShowcase = "README showcase"

    var id: String { rawValue }

    var weights: [String: Int] {
        let priorities: [TeamDiscipline: Int]
        switch self {
        case .balanced:
            priorities = [.reliability: 4, .architecture: 3, .performance: 2, .security: 2, .functionality: 3, .testing: 3, .experience: 4, .visualDesign: 4, .accessibility: 3, .branding: 3, .documentation: 2, .readmeShowcase: 2, .release: 2]
        case .bugs:
            priorities = [.reliability: 5, .testing: 4, .security: 2, .architecture: 2]
        case .visual:
            priorities = [.experience: 5, .visualDesign: 5, .accessibility: 3, .branding: 2]
        case .branding:
            priorities = [.branding: 5]
        case .performance:
            priorities = [.performance: 5, .architecture: 3, .testing: 3, .reliability: 1]
        case .features:
            priorities = [.functionality: 5, .experience: 4, .testing: 3, .architecture: 2, .visualDesign: 2, .accessibility: 2]
        case .documentation:
            priorities = [.documentation: 5]
        case .readmeShowcase:
            priorities = [.readmeShowcase: 5]
        }
        return Dictionary(uniqueKeysWithValues: priorities.map { ($0.key.rawValue, $0.value) })
    }
}

/// Choose how the orchestrator schedules enabled disciplines without changing their priorities.
enum TeamWorkflow: String, Codable, CaseIterable, Identifiable {
    case specialistTeam = "Specialist team"
    case continuousSwarm = "Continuous swarm"

    var id: String { rawValue }

    var description: String {
        switch self {
        case .specialistTeam: return "Assign specialists to complete focused improvements and repeat."
        case .continuousSwarm: return "Overlap discovery, implementation, review and integration as capacity allows."
        }
    }

    /// Additional instructions for concurrent operational roles within the existing authorized limits.
    var instructions: String {
        switch self {
        case .specialistTeam: return ""
        case .continuousSwarm:
            return """


            ### Concurrent operating roles

            Schedule four operational roles dynamically throughout the pass within the same concurrent agent limit and available runtime capacity.

            - Discovery: investigate distinct enabled disciplines, reproduce actionable problems, capture concrete evidence and add prioritized work to the shared queue. Continue discovery while independent implementation is underway.
            - Implementation: pick unclaimed, sufficiently evidenced queue items, own their affected files or isolated worktree and deliver coherent changes with targeted tests. Reassign available workers as independent tasks arrive.
            - Review and verification: independently inspect completed changes against their acceptance criteria. Exercise the affected application workflow, inspect real screenshots where applicable and validate regressions. Return specific failed checks and evidence to the implementation owner for correction.
            - Coordination and integration: maintain the queue and shared project knowledge, resolve overlapping ownership and dependencies, integrate verified work in dependency order as it finishes, and keep the final product runnable.

            Keep the roles overlapping where authorized capacity permits. Allocate review capacity according to outstanding risk, return available reviewers to implementation when checks pass, rotate roles when there are fewer agents than roles, and execute sequentially when necessary. The concurrent specialist limit, enabled disciplines, relative effort, permissions and user-authorized time remain the same across all roles. Do not invent work, duplicate investigations or spawn extra workers merely to fill a role.

            Track each work item through discovered, assigned, implemented, verified and integrated states, or mark it blocked with a concrete reason. An item is complete when its acceptance criteria and relevant checks pass and its result has been integrated into the authorized project state. Reopen an item for a demonstrated regression. Continue discovering independently while verification and integration are in progress. Before the pass ends, finish pending verification, resolve integration and summarize concrete delivered improvements, measured or observed results and outstanding blockers.
            """
        }
    }
}

/// A reusable team configuration that renders a complete, deterministic Markdown prompt locally.
struct TeamProfile: Codable, Equatable {
    var weights = TeamPreset.balanced.weights
    var targetAgents = 6
    var additionalInstructions = ""
    // Optional so existing saved profiles retain their original generated prompt.
    var workflow: TeamWorkflow?

    var agentLimit: Int { min(24, max(1, targetAgents)) }
    var active: [TeamDiscipline] { TeamDiscipline.allCases.filter { priority($0) > 0 } }
    var isValid: Bool { !active.isEmpty }

    /// Clamp persisted or imported weights to the supported scale.
    func priority(_ discipline: TeamDiscipline) -> Int {
        min(5, max(0, weights[discipline.rawValue] ?? 0))
    }

    /// Update a single discipline without changing its peers.
    mutating func setPriority(_ priority: Int, for discipline: TeamDiscipline) {
        weights[discipline.rawValue] = min(5, max(0, priority))
    }

    /// Whole-number workload shares use largest-remainder allocation and sum exactly to 100.
    var shares: [TeamDiscipline: Int] {
        let total = active.reduce(0) { $0 + priority($1) }
        guard total > 0 else { return [:] }
        var result = Dictionary(uniqueKeysWithValues: active.map { ($0, priority($0) * 100 / total) })
        let remainder = 100 - result.values.reduce(0, +)
        let ranked = active.sorted { (priority($0) * 100 % total) > (priority($1) * 100 % total) }
        for discipline in ranked.prefix(remainder) { result[discipline, default: 0] += 1 }
        return result
    }

    /// Generate the complete project-agnostic instructions for an orchestrator and its specialists.
    var prompt: String {
        let allocation = shares
        let specialistLines = active.sorted { priority($0) > priority($1) }.map { discipline in
            "- **\(discipline.name)** (priority \(priority(discipline))/5, approximately \(allocation[discipline] ?? 0)% of elective effort): \(discipline.responsibility)"
        }.joined(separator: "\n")
        let excluded = TeamDiscipline.allCases.filter { priority($0) == 0 }.map(\.name).joined(separator: ", ")
        let brandingSkill = priority(.branding) > 0 ? "\n## Specialist skill: brand-identity\n\nGive the branding specialist the complete following skill instructions, coordinating ownership of master artwork with other disciplines.\n\n" + BrandIdentitySkill.instructions : ""
        let readmeSkill = priority(.readmeShowcase) > 0 ? "\n## Specialist skill: comprehensive-readme\n\nGive the README specialist the complete following skill instructions, coordinating ownership with other disciplines.\n\n" + ReadmeSkill.instructions : ""
        return """
        # Mission: autonomous product improvement

        Operate as an experienced multidisciplinary team improving the existing application within the user's authorized project scope. Deliver meaningful, verified changes. Continue discovering and implementing valuable improvements across successive iterations, using the actual application as feedback whenever available.

        ## 1. Team and priorities

        The primary agent is the lead orchestrator and product manager. Coordinate up to \(agentLimit) concurrently open specialist agents, subject to the installed runtime's available capacity, permissions and included usage. Use independent agents with the appropriate skills, discover the project's real technology stack, allocate work according to the following relative effort targets, and reuse or redirect agents as tasks finish. Split high-priority disciplines into independent investigations or implementation tasks when useful; avoid overlapping writes, duplicate research, and unnecessary delegation. Execute useful work sequentially when capacity is limited.

        \(specialistLines.isEmpty ? "No elective disciplines selected." : specialistLines)

        \(excluded.isEmpty ? "All disciplines are enabled." : "Disabled elective disciplines (do not independently discover or expand work into these areas): \(excluded).")

        The orchestrator always coordinates priorities, dependencies, non-overlapping ownership, evidence, and integration. Assign a Git/integration specialist when useful. Essential correctness, relevant tests, documentation of actual changes, review and safe integration remain responsibilities for every enabled discipline. Disabled disciplines may assist only where necessary to complete or verify an enabled task.\(workflow?.instructions ?? "")

        ## 2. Discover and schedule

        Read repository instructions, project specification, source, tests, documentation, designs, configuration, entry points and Git status where relevant. Establish product purpose, intended users, confirmed requirements, existing decisions and current behavior. Launch the application early when applicable. Begin focused implementation as soon as sufficient evidence exists rather than repeatedly inspecting unchanged areas.

        Maintain a lightweight prioritized work queue with problem, location, evidence, proposed action, owner, dependencies and verification. Allocate the largest share of discovery and implementation to higher-priority enabled disciplines. Keep independent specialists working in parallel and continuously share findings with the orchestrator. Preserve existing user changes and use separate worktrees or file ownership when needed.

        ## 3. Implement, test and refine continuously

        For each coherent task, establish the problem and implement the smallest valuable improvement. Batch related changes, rebuild or reload where applicable, and exercise affected workflows using safe local fixtures. Investigate failures and rerun relevant checks after fixes. For material visual changes, compare representative actual screenshots and refine meaningful deficiencies. Use supported browser or native computer interaction tools where available. Report actual evidence, distinguish attempted checks from verified results and disclose unavailable capabilities.

        Review code, behavior, usability, visual consistency, accessibility and copy where relevant to the change. Keep the README and relevant documentation accurate. Avoid cosmetic churn, speculative rewrites and excessive verification cycles. If a task is blocked, continue useful independent tasks within enabled areas.

        \(DevelopmentWorkPolicy.instructions)

        ## 4. Integrate and repeat

        Inspect and respect existing Git and release conventions. Coordinate dependency order and review coherent changes before integration. Commit each verified improvement when authorized; push only to the authorized remote branch with appropriate permission. Preserve uncommitted work, branch protection and approval requirements. Do not deploy, change security settings, use production test data, perform destructive actions or publish externally without the user's authorization.

        Reassess the integrated product, record completed tasks and evidence, redirect specialists towards the next highest-value enabled work, and continue until the authorized pass ends, no genuinely useful in-scope work remains, or the session is stopped. Keep reporting concise: changes delivered, relevant checks, evidence, integration status and actual blockers. Do not fabricate results or claim unsupported capabilities.

        \(brandingSkill)
        \(readmeSkill)
        \(additionalInstructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "" : "## 5. Additional project instructions\n\n" + additionalInstructions.trimmingCharacters(in: .whitespacesAndNewlines))
        """
    }
}

/// Load standalone bundled skills once so generated prompts remain portable and self-contained.
private enum BundledSpecialistSkill {
    static func instructions(named name: String, fallback: String) -> String {
        let url = Bundle.main.url(forResource: "SKILL", withExtension: "md", subdirectory: "Skills/" + name)
        if let url, let text = try? String(contentsOf: url, encoding: .utf8),
           let body = text.range(of: "\n---\n") {
            return String(text[body.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return fallback
    }
}

/// Comprehensive repository presentation skill.
enum ReadmeSkill {
    static let instructions = BundledSpecialistSkill.instructions(named: "comprehensive-readme", fallback: "Create a benefit-led README using verified capabilities, original branding, authentic application screenshots where available, accurate installation instructions, accessible local assets and verified links. Report unavailable capabilities honestly.")
}

/// Original visual identity and artwork skill.
enum BrandIdentitySkill {
    static let instructions = BundledSpecialistSkill.instructions(named: "brand-identity", fallback: "Create original logos, application icons, marketing imagery and a cohesive brand kit. Use available native image generation and local artwork tools, save and inspect real assets, integrate authorized brand surfaces and report actual verification and unavailable capabilities.")
}
