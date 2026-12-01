import InsteonProtocol
import Testing
@testable import InsteonCore

/// How an engine is written on the wire and in files, once, for every front end.
@Suite(.timeLimit(.minutes(1)))
struct EngineWireNameTests {

  @Test("writes each engine as the catalog and the files spell it")
  func wireNames() {

    #expect(InsteonEngine.allCases.map(\.wireName) == ["i1", "i2", "i2cs"])

  }

  @Test("reads each engine from its backup spelling, and back")
  func backupRoundTrip() {

    for engine in InsteonEngine.allCases {
      #expect(InsteonEngine(BackupEngine(engine)) == engine)
      #expect(BackupEngine(engine).rawValue == engine.wireName)
    }

  }

}
