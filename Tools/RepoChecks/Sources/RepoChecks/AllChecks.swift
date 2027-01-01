import Foundation
import RepoCheckSupport

/// Runs every check that reads the working tree, one after another, and fails if any fails.
///
/// It's the one command to run before a push, and the one CI runs, so the two can't drift apart.
/// Each check's report follows a line with its name, and a check that fails or can't run doesn't
/// stop the ones after it. The last line names the checks that failed, on standard error, or says
/// that every check passed.
///
/// `allowlist-growth` isn't in it, since it compares with a base ref, nor is
/// `catalog-manifest`, which reads one file and prints a field, nor `pull-request-description`,
/// which reads a pull request from the environment.
public struct AllChecks: RepoCheck {
  /// A check and the subcommand that runs it alone.
  public struct Entry {
    public let name: String
    public let check: any RepoCheck

    public init(name: String, check: any RepoCheck) {
      self.name = name
      self.check = check
    }
  }

  /// The checks that read the working tree, each with its default files, in the order CI ran them.
  public static var standard: [Entry] {
    [
      Entry(name: "terms", check: TermsCheck()),
      Entry(name: "agent-instructions", check: AgentInstructionsCheck()),
      Entry(name: "workflows", check: WorkflowsCheck()),
      Entry(name: "time-limits", check: TimeLimitsCheck()),
      Entry(name: "cli-thin", check: CLIThinCheck()),
      Entry(name: "app-thin", check: AppThinCheck()),
      Entry(name: "server-layers", check: ServerLayerCheck()),
      Entry(name: "command-layers", check: CommandLayerCheck()),
      Entry(name: "interface-layers", check: InterfaceLayerCheck()),
      Entry(name: "generic-libraries", check: GenericLibrariesCheck()),
      Entry(name: "dependencies", check: DependenciesCheck()),
      Entry(name: "concurrency", check: ConcurrencyCheck()),
      Entry(name: "credentials", check: CredentialsCheck()),
      Entry(name: "device-neutral", check: DeviceNeutralCheck()),
      Entry(name: "device-conditionals", check: DeviceConditionalsCheck()),
      Entry(name: "device-vocabulary", check: DeviceVocabularyCheck()),
      Entry(name: "public-api", check: PublicAPICheck()),
      Entry(name: "timeless-docs", check: TimelessDocsCheck()),
      Entry(name: "private-details", check: PrivateDetailsCheck()),
    ]
  }

  /// The checks to run, in order.
  public var checks: [Entry]

  public init(checks: [Entry] = AllChecks.standard) {
    self.checks = checks
  }

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    var failed: [String] = []
    for entry in checks {
      console.write("== \(entry.name)")
      do {
        if try entry.check.run(in: root, console: console) != .passed {
          failed.append(entry.name)
        }
      } catch let failure as CheckFailure {
        console.writeError(failure.message)
        failed.append(entry.name)
      } catch {
        // Any other error, such as a file that isn't UTF-8, stops only this check.
        console.writeError(String(describing: error))
        failed.append(entry.name)
      }
    }
    if failed.isEmpty {
      console.write("Every check passed: \(checks.map(\.name).joined(separator: ", ")).")
      return .passed
    }
    console.writeError("Failed: \(failed.joined(separator: ", ")).")
    return .failed
  }
}
