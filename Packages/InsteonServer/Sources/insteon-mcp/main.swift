import Foundation
import InsteonMCP
import InsteonPluginKit

/// A Model Context Protocol server over standard input and output, so an assistant on this computer
/// can list the service's devices, read one and turn one on or off.
let help = """
Usage: insteon-mcp [--service URL] [--token-file PATH]

An assistant, such as Claude Desktop, starts this and speaks the Model Context Protocol to it on
standard input and output. It asks a running insteon-server, and holds no Hub password.

--service URL       The service's address (default: http://127.0.0.1:8080).
--token-file PATH   A file that holds a client token, readable only by you. Without it, the token
                    is read from the INSTEON_PLUGIN_TOKEN environment variable.

A control client lists, reads and switches. A read client only lists.
"""

func fail(_ message: String) -> Never {
  FileHandle.standardError.write(Data((message + "\n").utf8))
  exit(2)
}

var serviceText = "http://127.0.0.1:8080"
var tokenFile: String?
var arguments = CommandLine.arguments.dropFirst().makeIterator()
while let argument = arguments.next() {
  switch argument {
  case "--help": print(help); exit(0)
  case "--service", "--token-file":
    guard let value = arguments.next() else { fail("\(argument) needs a value.\n\n" + help) }
    if argument == "--service" { serviceText = value } else { tokenFile = value }
  default: fail(help)
  }
}
guard let url = URL(string: serviceText), url.scheme == "http" || url.scheme == "https", url.host != nil else {
  fail("--service must be an http or https address.")
}
var token = ProcessInfo.processInfo.environment["INSTEON_PLUGIN_TOKEN"] ?? ""
if let tokenFile {
  guard let contents = try? String(contentsOfFile: tokenFile, encoding: .utf8) else { fail("The token file can't be read.") }
  token = contents
}
token = token.trimmingCharacters(in: .whitespacesAndNewlines)
guard !token.isEmpty else { fail("Give --token-file, or set INSTEON_PLUGIN_TOKEN to a client's token.") }

let server = MCPServer(tools: DeviceTools(service: ServiceClient(baseURL: url, token: token)))
while let line = readLine() {
  if let answer = await server.answer(line) {
    try FileHandle.standardOutput.write(contentsOf: Data((answer + "\n").utf8))
  }
}
