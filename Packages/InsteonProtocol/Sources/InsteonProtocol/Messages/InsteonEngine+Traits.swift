/// What differs between engines, each defined once here. Code that decides by one of these asks
/// for the trait; a command's `minimumEngine` says which engines take it.
///
/// A trait is what the engine alone decides. What one product does differently from the rest of
/// its engine belongs in the Insteon device catalog.
package enum InsteonEngineTrait: CaseIterable, Sendable {

  /// The engine's version reply is told apart from the others'.
  case reportsItsVersion

  /// The device takes Enter Linking Mode, so it can be linked without its SET button.
  case takesRemoteLinking

  /// Its ALL-Link database is read and written a record at a time, with extended messages.
  case readsDatabaseByRecord

  /// Its extended messages carry a checksum.
  case requiresChecksum

  /// It rejects a modem it isn't linked to.
  case rejectsUnlinkedModem

  /// Set Operating Flags works only as an extended message.
  case requiresExtendedFlagWrites

}

extension InsteonEngine {

  /// Whether the engine has a trait.
  package func has(_ trait: InsteonEngineTrait) -> Bool {

    switch trait {
    case .reportsItsVersion:
      true
    case .takesRemoteLinking, .readsDatabaseByRecord:
      self >= .i2
    case .requiresChecksum, .rejectsUnlinkedModem, .requiresExtendedFlagWrites:
      self >= .i2cs
    }

  }

  /// Whether a bench run has shown what ``has(_:)`` says, on at least one product. `false`
  /// means it rests on Insteon's documents. A trait an engine lacks is seen only where a run
  /// showed the lack.
  package func isSeenOnHardware(_ trait: InsteonEngineTrait) -> Bool {

    switch (self, trait) {
    case (.i1, _):
      false
    case (.i2, .reportsItsVersion), (.i2, .takesRemoteLinking), (.i2, .readsDatabaseByRecord):
      true
    case (.i2, .requiresChecksum), (.i2, .rejectsUnlinkedModem), (.i2, .requiresExtendedFlagWrites):
      false
    case (.i2cs, _):
      true
    }

  }

}
