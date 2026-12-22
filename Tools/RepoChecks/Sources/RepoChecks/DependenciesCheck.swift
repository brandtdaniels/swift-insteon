import Foundation
import RepoCheckSupport

/// Checks that each package depends on no outside package but the ones listed for it here.
///
/// An app that depends on this repository resolves what the root manifest names, so a transport, a
/// web framework or a binary stays out of it. Every manifest is read, and it fails on:
///
/// - a manifest ``manifests`` doesn't list, so a new package shows in review;
/// - a dependency on an outside package the manifest doesn't list, or one whose address isn't
///   a plain string literal;
/// - a path to anything but a listed package of this repository;
/// - a binary target;
/// - a listed manifest or package that isn't there any more.
public struct DependenciesCheck: RepoCheck {
  /// The outside packages each manifest may depend on, by the manifest's path.
  static let standard: [String: Set<String>] = [
    "Package.swift": [
      "https://github.com/apple/swift-crypto.git"
    ],
    "Apps/InsteonApp/Package.swift": [],
    "Packages/InsteonServer/Package.swift": [
      "https://github.com/apple/swift-crypto.git",
      "https://github.com/apple/swift-http-types.git",
      "https://github.com/apple/swift-log.git",
      "https://github.com/apple/swift-nio.git",
      "https://github.com/hummingbird-project/hummingbird.git",
      "https://github.com/swift-server/swift-service-lifecycle.git"
    ],
    "Tools/BenchRecord/Package.swift": [
      "https://github.com/apple/swift-argument-parser.git"
    ],
    "Tools/RepoChecks/Package.swift": [
      "https://github.com/apple/swift-argument-parser.git"
    ]
  ]

  let manifests: [String: Set<String>]

  public init() {
    self.init(manifests: Self.standard)
  }

  init(manifests: [String: Set<String>]) {
    self.manifests = manifests
  }

  public func run(in root: URL, console: Console) throws -> CheckStatus {
    let found = try problems(in: root)

    console.write(found.isEmpty ? "Every package depends only on the outside packages listed for it." : found.joined(separator: "\n"))

    return CheckStatus(findings: found)
  }

  func problems(in root: URL) throws -> [String] {
    var found: [String] = []
    var read = Set<String>()

    for entry in try SourceFiles.entries(under: root) where !entry.isDirectory && Self.isManifest(entry.components.last!) {
      let path = entry.relativePath
      guard let allowed = manifests[path] else {
        found.append("\(path): is a manifest DependenciesCheck.manifests doesn't list; list it with the outside packages it needs, or keep the package in a repository of its own")
        continue
      }
      read.insert(path)
      var used = Set<String>()

      for call in Self.calls(in: try TextFile.read(entry.url(under: root))) {
        let place = "\(path):\(call.line):"
        switch call.kind {
        case .binaryTarget:
          found.append("\(place) has a binary target, whose code can't be read here; keep it in a repository of its own")
        case let .url(url):
          used.insert(url)
          if !allowed.contains(url) {
            found.append("\(place) depends on \(url), which it doesn't list; add it to DependenciesCheck.manifests, or keep what needs it in a repository of its own")
          }
        case let .path(target):
          if !isPackage(target, from: Array(entry.components.dropLast())) {
            found.append("\(place) depends on the path \(target), which isn't a listed package of this repository")
          }
        case .unreadable:
          found.append("\(place) has a dependency this check can't read; write its url or path as a plain string")
        }
      }

      for url in allowed.subtracting(used).sorted() {
        found.append("\(path): no longer depends on \(url), so remove it from DependenciesCheck.manifests")
      }
    }

    for path in Set(manifests.keys).subtracting(read).sorted() {
      found.append("\(path): is listed, but there is no such manifest, so remove it from DependenciesCheck.manifests")
    }

    return found
  }

  /// Whether a file is a manifest: `Package.swift`, or one for a version of Swift, such as `Package@swift-6.4.swift`.
  private static func isManifest(_ name: String) -> Bool {
    name == "Package.swift" || (name.hasPrefix("Package@swift-") && name.hasSuffix(".swift"))
  }

  /// Whether a path from a manifest's directory leads to a listed package.
  private func isPackage(_ path: String, from directory: [String]) -> Bool {
    guard !path.hasPrefix("/"), !path.hasPrefix("~") else { return false }
    var components = directory
    for part in path.split(separator: "/") where part != "." {
      if part == ".." {
        if components.isEmpty { return false }
        components.removeLast()
      } else {
        components.append(String(part))
      }
    }
    return manifests[(components + ["Package.swift"]).joined(separator: "/")] != nil
  }

  struct Call {
    enum Kind {
      case url(String), path(String), binaryTarget, unreadable
    }

    let line: Int
    let kind: Kind
  }

  /// The dependencies and binary targets a manifest's text declares.
  static func calls(in text: String) -> [Call] {
    let source = withoutComments(text)
    // The simple boundary: Unicode's default one finds no break at the dot in `Dependency.package`.
    return source.matches(of: /\b(package|binaryTarget)\s*\(/.wordBoundaryKind(.simple)).map { match in
      let line = source[..<match.range.lowerBound].count(where: \.isNewline) + 1
      if match.output.1 == "binaryTarget" { return Call(line: line, kind: .binaryTarget) }
      guard let arguments = arguments(in: source[match.range.upperBound...]) else { return Call(line: line, kind: .unreadable) }
      if let url = arguments.firstMatch(of: /\burl\s*:\s*"([^"\\]*)"(?=\s*(?:,|$))/.wordBoundaryKind(.simple)) { return Call(line: line, kind: .url(String(url.output.1))) }
      if let path = arguments.firstMatch(of: /\bpath\s*:\s*"([^"\\]*)"(?=\s*(?:,|$))/.wordBoundaryKind(.simple)) { return Call(line: line, kind: .path(String(path.output.1))) }
      return Call(line: line, kind: .unreadable)
    }
  }

  /// The text up to the parenthesis that closes a call, or nil if none does.
  private static func arguments(in text: Substring) -> Substring? {
    var depth = 0
    var inString = false
    var index = text.startIndex
    while index < text.endIndex {
      switch text[index] {
      case "\\" where inString: index = text.index(after: index)
      case "\"": inString.toggle()
      case "(" where !inString: depth += 1
      case ")" where !inString:
        if depth == 0 { return text[..<index] }
        depth -= 1
      default: break
      }
      if index < text.endIndex { index = text.index(after: index) }
    }
    return nil
  }

  /// The text with each comment replaced by a space and its line feeds, so lines keep their numbers.
  /// Unlike ``SwiftCodeScanner``, it keeps the string literals, which hold the addresses.
  private static func withoutComments(_ text: String) -> String {
    let characters: [Character] = text.map { $0 }
    var kept = ""
    var inString = false
    var inLineComment = false
    var depth = 0
    var index = 0
    while index < characters.count {
      let character = characters[index]
      let next = index + 1 < characters.count ? characters[index + 1] : nil
      if character.isNewline {
        inLineComment = false
        kept.append(character)
      } else if inLineComment {
        // Left out.
      } else if depth > 0 {
        if character == "/", next == "*" { depth += 1; index += 1 }
        if character == "*", next == "/" { depth -= 1; index += 1 }
      } else if inString, character == "\\", let next {
        kept.append(character)
        kept.append(next)
        index += 1
      } else if !inString, character == "/", next == "/" {
        inLineComment = true
      } else if !inString, character == "/", next == "*" {
        depth = 1
        kept.append(" ")
        index += 1
      } else {
        if character == "\"" { inString.toggle() }
        kept.append(character)
      }
      index += 1
    }
    return kept
  }
}
