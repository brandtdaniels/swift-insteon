import ArgumentParser
import Foundation
import RepoCheckSupport
import RepoChecks

@main
struct RepoCheckCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "repo-check",
    abstract: "Checks the repository against its rules.",
    discussion: "Each check exits with status 0 if it finds nothing and 1 if it finds a problem.",
    subcommands: [AllCommand.self, AgentInstructionsCommand.self, WorkflowsCommand.self, TermsCommand.self, CLIThinCommand.self, AppThinCommand.self, ServerLayerCommand.self, CommandLayerCommand.self, InterfaceLayerCommand.self, GenericLibrariesCommand.self, DependenciesCommand.self, ConcurrencyCommand.self, CredentialsCommand.self, DeviceNeutralCommand.self, DeviceConditionalsCommand.self, DeviceVocabularyCommand.self, TimeLimitsCommand.self, PublicAPICommand.self, TimelessDocsCommand.self, PrivateDetailsCommand.self, AllowListGrowthCommand.self, CatalogManifestCommand.self, PullRequestDescriptionCommand.self]
  )
}

/// The options every check takes.
struct RootOptions: ParsableArguments {
  @Option(help: "The repository. The current directory by default.")
  var root: String?

  var rootURL: URL {
    URL(fileURLWithPath: root ?? FileManager.default.currentDirectoryPath, isDirectory: true)
  }
}

extension RepoCheck {
  /// Runs the check on standard output and exits with its status if it didn't pass.
  func runAsCommand(_ options: RootOptions) throws {
    let console = StandardConsole()
    let status: CheckStatus
    do {
      status = try run(in: options.rootURL, console: console)
    } catch let failure as CheckFailure {
      console.writeError(failure.message)
      throw ExitCode.failure
    }
    if status != .passed {
      throw ExitCode(status.rawValue)
    }
  }
}

struct AllCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "all",
    abstract: "Runs every check that reads the working tree and fails if any fails."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try AllChecks().runAsCommand(options)
  }
}

struct AgentInstructionsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "agent-instructions",
    abstract: "Checks that CLAUDE.md only imports AGENTS.md and .claude/skills only links to .agents/skills."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try AgentInstructionsCheck().runAsCommand(options)
  }
}

struct WorkflowsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "workflows",
    abstract: "Checks that the workflows pin their actions and images and limit their jobs."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try WorkflowsCheck().runAsCommand(options)
  }
}

struct TermsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "terms",
    abstract: "Checks the docs and comments for the terms CONVENTIONS.md rules out."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try TermsCheck().runAsCommand(options)
  }
}

/// The options of a check that keeps an allow-list.
struct AllowListOptions: ParsableArguments {
  @Option(help: "The known lines. Scripts/ under the repository by default.")
  var allowlist: String?

  @Flag(help: "Write the allow-list from the sources.")
  var update = false
}

struct CLIThinCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "cli-thin",
    abstract: "Checks that the insteon command and every other interface leave device behavior to the libraries."
  )

  @OptionGroup var options: RootOptions
  @OptionGroup var allowList: AllowListOptions

  @Option(name: .customLong("sources"), help: "A directory of sources to check; may be given more than once.")
  var sources: [String] = []

  func run() throws {
    var check = CLIThinCheck(update: allowList.update)
    check.sources = sources.isEmpty ? nil : sources.map { URL(fileURLWithPath: $0, isDirectory: true) }
    check.allowlist = allowList.allowlist.map { URL(fileURLWithPath: $0) }
    try check.runAsCommand(options)
  }
}

struct ServerLayerCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "server-layers",
    abstract: "Checks that the HTTP server doesn't import or depend on the command's libraries."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try ServerLayerCheck().runAsCommand(options)
  }
}

struct CommandLayerCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "command-layers",
    abstract: "Checks that the insteon command imports and depends on no Insteon module but the three it may."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try CommandLayerCheck().runAsCommand(options)
  }
}

struct InterfaceLayerCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "interface-layers",
    abstract: "Checks that every target not listed as a library imports only the libraries made for an interface."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try InterfaceLayerCheck().runAsCommand(options)
  }
}

struct GenericLibrariesCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "generic-libraries",
    abstract: "Checks that the libraries that stand alone, such as InsteonPluginKit, import no other Insteon module."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try GenericLibrariesCheck().runAsCommand(options)
  }
}

struct TimelessDocsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "timeless-docs",
    abstract: "Checks that no Markdown file is a dated report or holds a date in its prose."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try TimelessDocsCheck().runAsCommand(options)
  }
}

struct DependenciesCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "dependencies",
    abstract: "Checks that each package depends on no outside package but the ones listed for it."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try DependenciesCheck().runAsCommand(options)
  }
}

struct AppThinCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "app-thin",
    abstract: "Checks that an app's shared sources import only the libraries an interface may use."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try AppThinCheck().runAsCommand(options)
  }
}

struct ConcurrencyCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "concurrency",
    abstract: "Checks the libraries for unstructured tasks, unchecked Sendable types and real clocks."
  )

  @OptionGroup var options: RootOptions
  @OptionGroup var allowList: AllowListOptions

  @Option(help: "The packages directory, each package with Sources. Packages/ under the repository by default.")
  var packages: String?

  func run() throws {
    try ConcurrencyCheck(
      packages: packages.map { URL(fileURLWithPath: $0, isDirectory: true) },
      allowlist: allowList.allowlist.map { URL(fileURLWithPath: $0) },
      update: allowList.update
    ).runAsCommand(options)
  }
}

struct CredentialsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "credentials",
    abstract: "Checks that no credential is written into a string by interpolation."
  )

  @OptionGroup var options: RootOptions
  @OptionGroup var allowList: AllowListOptions

  @Option(help: "The packages directory, each package with Sources. Packages/ under the repository by default.")
  var packages: String?

  func run() throws {
    try CredentialsCheck(
      packages: packages.map { URL(fileURLWithPath: $0, isDirectory: true) },
      allowlist: allowList.allowlist.map { URL(fileURLWithPath: $0) },
      update: allowList.update
    ).runAsCommand(options)
  }
}

struct DeviceNeutralCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "device-neutral",
    abstract: "Checks that the code, its tests and the tools name no real device."
  )

  @OptionGroup var options: RootOptions
  @OptionGroup var allowList: AllowListOptions

  @Option(help: "The catalog the words come from. The bundled one by default.")
  var catalog: String?

  func run() throws {
    try DeviceNeutralCheck(
      catalog: catalog.map { URL(fileURLWithPath: $0) },
      allowlist: allowList.allowlist.map { URL(fileURLWithPath: $0) },
      update: allowList.update
    ).runAsCommand(options)
  }
}

struct DeviceConditionalsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "device-conditionals",
    abstract: "Checks that no code branches on a kind of device, which the catalog describes."
  )

  @OptionGroup var options: RootOptions
  @OptionGroup var allowList: AllowListOptions

  func run() throws {
    try DeviceConditionalsCheck(
      allowlist: allowList.allowlist.map { URL(fileURLWithPath: $0) },
      update: allowList.update
    ).runAsCommand(options)
  }
}

struct DeviceVocabularyCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "device-vocabulary",
    abstract: "Checks that no code outside the catalog's reader names what only the catalog defines."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try DeviceVocabularyCheck().runAsCommand(options)
  }
}

struct TimeLimitsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "time-limits",
    abstract: "Checks that every async test has a time limit."
  )

  @OptionGroup var options: RootOptions

  @Option(name: .customLong("tests"), help: "A directory of tests to check; may be given more than once.")
  var tests: [String] = []

  func run() throws {
    var check = TimeLimitsCheck()
    check.roots = tests.isEmpty ? nil : tests.map { URL(fileURLWithPath: $0, isDirectory: true) }
    try check.runAsCommand(options)
  }
}

struct PublicAPICommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "public-api",
    abstract: "Checks that InsteonCore's public API matches its list."
  )

  @OptionGroup var options: RootOptions

  @Option(help: "InsteonCore's sources. Packages/InsteonCore/Sources/InsteonCore under the repository by default.")
  var sources: String?

  @Option(name: .customLong("list"), help: "The committed list. Scripts/insteoncore-public-api.txt by default.")
  var list: String?

  @Flag(help: "Write the list from the sources.")
  var update = false

  func run() throws {
    try PublicAPICheck(
      sources: sources.map { URL(fileURLWithPath: $0, isDirectory: true) },
      list: list.map { URL(fileURLWithPath: $0) },
      update: update
    ).runAsCommand(options)
  }
}

struct AllowListGrowthCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "allowlist-growth",
    abstract: "Checks that no allow-list gained an entry compared with the base."
  )

  @OptionGroup var options: RootOptions

  @Option(help: "The ref to compare with, such as origin/main.")
  var base: String

  func run() throws {
    try AllowListGrowthCheck(base: base).runAsCommand(options)
  }
}

struct PullRequestDescriptionCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "pull-request-description",
    abstract: "Checks that a pull request's description follows the template.",
    discussion: "Reads the description from PR_BODY, whether it is a draft from PR_DRAFT and its head commit from HEAD_SHA."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try PullRequestDescriptionCheck(environment: ProcessInfo.processInfo.environment).runAsCommand(options)
  }
}

struct CatalogManifestCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "catalog-manifest",
    abstract: "Prints a field of a catalog manifest: sha256, version, or both."
  )

  @Argument(help: "The manifest.json file.")
  var file: String

  @Option(help: "The field to print: sha256 or version. Both, separated by a space, by default.")
  var field: String?

  func run() throws {
    let url = URL(fileURLWithPath: file)
    let console = StandardConsole()
    do {
      if let field {
        guard let known = CatalogManifest.Field(rawValue: field) else {
          throw ValidationError("The field is sha256 or version.")
        }
        console.write(try CatalogManifest.value(of: known, at: url))
      } else {
        console.write(try CatalogManifest.value(of: .sha256, at: url) + " " + CatalogManifest.value(of: .version, at: url))
      }
    } catch let failure as CheckFailure {
      console.writeError(failure.message)
      throw ExitCode.failure
    }
  }
}

struct PrivateDetailsCommand: ParsableCommand {
  static let configuration = CommandConfiguration(
    commandName: "private-details",
    abstract: "Checks that the instructions name no person, home or owned device."
  )

  @OptionGroup var options: RootOptions

  func run() throws {
    try PrivateDetailsCheck().runAsCommand(options)
  }
}
