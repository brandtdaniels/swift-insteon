import Foundation
import InsteonDeviceCatalog

@testable import BenchRecord

/// An invented catalog with one device, whose command set has an entry of every kind a bench run
/// treats differently.
enum BenchCatalog {
  static let json = #"""
    {
      "devices": [{
        "model": "9701",
        "name": "Example Sparkler",
        "identities": [{ "category": "0x01", "subcategory": "0x7B" }],
        "commandSets": [
          { "commandSet": "exampleSparkler", "category": "0x01", "subcategory": "0x7B", "firmware": { "except": ["0x42"] } },
          { "commandSet": "exampleOldSparkler", "category": "0x01", "subcategory": "0x7B", "firmware": { "only": ["0x42"] } }
        ],
        "capabilities": [],
        "sources": ["A"]
      }],
      "commandSets": [{
        "id": "exampleSparkler",
        "name": "Example sparkler",
        "description": "Sparkles.",
        "operatingFlags": [
          { "name": "sparkle", "description": "Sparkles.", "query": "0x00", "bit": "0x01", "on": "0x02", "off": "0x03" },
          { "name": "silence", "description": "Sends nothing.", "query": "0x00", "bit": "0x02", "on": "0x04", "off": "0x05", "guard": "keep" },
          { "name": "sealed", "description": "Can't be linked.", "query": "0x00", "bit": "0x04", "on": "0x06", "off": "0x07", "guard": "neverSet" },
          { "name": "glitter", "description": "Glitters.", "query": "0x00", "bit": "0x08" }
        ],
        "readings": [{ "name": "sparkCount", "description": "Counts sparks.", "query": "0x01" }],
        "flagCommands": [
          { "name": "sealOn", "description": "Seals.", "effect": "destructive", "idempotent": true, "guard": "never", "command2": "0x06" }
        ],
        "extendedSettings": {
          "perButton": false,
          "values": [
            { "name": "lingerTime", "description": "Lingers.", "byte": 3 },
            { "name": "sparkBits", "description": "Holds the flags.", "byte": 5, "flagsQuery": "0x00" },
            { "name": "sparkNoise", "description": "Noise.", "byte": 4 }
          ],
          "writes": [
            { "name": "lingerTime", "description": "Sets it.", "selector": "0x02", "perButton": false, "bytes": [{ "position": 3, "value": "lingerTime" }] },
            { "name": "sparkBits", "description": "Sets the flags.", "selector": "0x04", "perButton": false, "bytes": [{ "position": 3, "value": "sparkBits" }] },
            { "name": "fuse", "description": "Sets a value that can't be read.", "selector": "0x03", "perButton": false, "bytes": [{ "position": 3, "value": "fuseLength" }] }
          ]
        },
        "standardCommands": [
          { "name": "sparkNow", "description": "Sparks.", "effect": "actuation", "idempotent": true, "command1": "0x40", "command2": "0x01" },
          { "name": "answer", "description": "Answers.", "effect": "readOnly", "idempotent": true, "command1": "0x0F", "command2": "0x00" },
          { "name": "eraseAll", "description": "Erases.", "effect": "destructive", "idempotent": false, "command1": "0x41", "command2": "0x01" }
        ],
        "serialCommands": [
          { "name": "openPairing", "description": "Opens.", "effect": "link", "idempotent": false, "number": "0x64" }
        ],
        "extendedCommands": [
          { "name": "newerThing", "description": "Has an effect no one knows.", "effect": "somethingNew", "idempotent": true, "command1": "0x2F", "command2": "0x09" }
        ],
        "sources": ["A"]
      }, {
        "id": "exampleOldSparkler",
        "name": "Example old sparkler",
        "description": "Sparkles once.",
        "standardCommands": [
          { "name": "sparkOnce", "description": "Sparks.", "effect": "actuation", "idempotent": true, "command1": "0x40", "command2": "0x01" }
        ],
        "sources": ["A"]
      }, {
        "id": "exampleSparkFallback",
        "name": "Example spark fallback",
        "description": "For a device of the category no profile describes.",
        "standardCommands": [
          { "name": "sparkOn", "description": "Sparks.", "effect": "actuation", "idempotent": true, "command1": "0x11", "command2": "0xFF" }
        ],
        "groupTypes": [{ "name": "lamp", "label": "Light", "kind": "dimmer" }],
        "categoryFallback": { "category": "0x01", "linksAtLoadLevel": true },
        "sources": ["A"]
      }]
    }
    """#

  static func catalog() throws -> DeviceCatalog {
    try DeviceCatalog(json: Data(json.utf8))
  }

  static let commit = "0123456789abcdef0123456789abcdef01234567"

  /// A record with one device, the first of the catalog, with nothing marked.
  static func record() throws -> BenchRecord {
    var record = BenchRecord(commit: commit, repository: "/invented", catalog: "/invented/catalog.json", catalogDigest: "0")
    try record.add(BenchDevice(name: "sparkler", category: 0x01, subcategory: 0x7B, firmware: 0x41), in: catalog())
    return record
  }

  /// The record with every item of its device marked passed, and put back where that's needed.
  static func finishedRecord(observed: Bool = true) throws -> BenchRecord {
    var record = try record()
    let items = try record.device(named: "sparkler").items(in: catalog()).filter { $0.kind != .offLimits }
    try record.mark(items.map(\.name), of: "sparkler", as: BenchMark(outcome: .passed, putBack: true), in: catalog())
    if observed {
      let seen = BenchMark(outcome: .passed, note: "Seen")
      try record.mark(BenchRecord.observations.map(\.name), of: "sparkler", as: seen, in: catalog())
    }
    return record
  }

  /// The finished record with the device's links removed.
  static func releasableRecord() throws -> BenchRecord {
    var record = try finishedRecord()
    try record.mark([BenchRecord.unlinked], of: "sparkler", as: BenchMark(outcome: .passed), in: catalog())
    return record
  }
}
