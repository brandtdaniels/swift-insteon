import Foundation
import InsteonScheduling
import InsteonService
import InsteonProtocol
import InsteonCore

/// Swift-rendered pages and device fragments, enhanced by a local browser helper.
enum HTMLRenderer {
  /// The pages a person moves between with the tabs.
  private enum Tab: String, CaseIterable {
    case devices = "Devices", scenes = "Scenes", schedules = "Schedules", settings = "Settings"
    var path: String { self == .devices ? "/" : "/" + rawValue.lowercased() }
  }

  /// The plain style every signed-in page uses: flat full-width rows with dividers, and controls that look
  /// the same on every platform.
  private static let style = """
    :root{color-scheme:light dark;font-family:system-ui,sans-serif}body{margin:0;background:Canvas;color:CanvasText;line-height:1.4}
    nav{display:flex;max-width:40rem;margin:auto;border-bottom:1px solid GrayText}nav a{flex:1;text-align:center;padding:.9rem .3rem .7rem;border-bottom:3px solid transparent;color:GrayText;text-decoration:none}
    nav a[aria-current]{border-bottom-color:LinkText;color:LinkText}
    .page{max-width:40rem;margin:auto;padding:1rem}h1{font-size:1.2rem;margin:0 0 .5rem}h3{font-size:1rem;font-weight:500;margin:0}
    h2{font-size:.9rem;margin:1.2rem 0 0;padding-bottom:.3rem;border-bottom:2px solid}
    article{padding:.6rem 0;border-bottom:1px solid GrayText}.row{display:flex;align-items:center;gap:.75rem}.grow{flex:1;min-width:0}
    .state,small{display:block;margin:0;color:GrayText;font-size:.85rem}
    .switch{display:flex}.switch form{display:flex}.switch button{width:3.5rem;border-radius:0}.switch form:first-child button{border-radius:3px 0 0 3px;border-right:0}.switch form:last-child button{border-radius:0 3px 3px 0}
    button,input,select{font:inherit;min-height:2.6rem;border:1px solid GrayText;border-radius:3px;background:Canvas;color:CanvasText}button{padding:.3rem .8rem;cursor:pointer}
    button[aria-pressed=true]{background:CanvasText;color:Canvas}input{padding:0 .5rem;max-width:100%;box-sizing:border-box}input[type=number]{width:6rem}input[type=checkbox]{min-height:0}
    summary{cursor:pointer;color:LinkText;font-size:.85rem;padding:.3rem 0}details form{display:flex;align-items:end;gap:.5rem;flex-wrap:wrap;margin:.5rem 0}a{color:LinkText}
    .error{border-inline-start:.25rem solid;padding:.5rem .75rem}article:target{outline:2px solid Highlight;outline-offset:3px}article[aria-busy=true]{opacity:.7}
    """

  /// A signed-in page: the tabs, then its content.
  private static func layout(title: String, tab: Tab, script: Bool, body: String) -> String {
    let tabs = Tab.allCases.map { "<a href=\"" + $0.path + "\"" + ($0 == tab ? " aria-current=\"page\"" : "") + ">" + $0.rawValue + "</a>" }.joined()
    return """
    <!doctype html>
    <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    \(script ? "<script src=\"/controls.js\" defer></script>\n" : "")<title>\(title)</title><style>
    \(style)
    </style></head><body><nav>\(tabs)</nav><div class="page">
    \(body)
    </div></body></html>
    """
  }

  /// The heading a device is listed under, and the key the headings sort by: rooms, then devices
  /// with no room, then those that never answered. The card carries both, so the browser helper can
  /// move it when they change.
  private static func section(of device: ServiceDevice) -> (heading: String, order: String) {
    if !device.hasAnswered { return ("Never answered", "2") }
    // One heading for one room, however its capitals and accents were typed.
    return device.room.map { room in
      let heading = room.precomposedStringWithCanonicalMapping
      return (heading, "0" + heading.lowercased())
    } ?? ("No room", "1")
  }

  private static func sections(_ devices: [ServiceDevice], card: (ServiceDevice) -> String) -> String {
    let groups = Dictionary(grouping: devices) { section(of: $0).order }
    return groups.keys.sorted().map { order in
      let members = groups[order, default: []]
      return "<section data-order=\"" + escape(order) + "\"><h2>" + escape(section(of: members[0]).heading) + "</h2>" + members.map(card).joined(separator: "\n") + "</section>"
    }.joined(separator: "\n")
  }

  static func page(devices: [ServiceDevice], formKey: String, notice: String? = nil, error: String? = nil, failedAddress: String? = nil, hubNotice: String? = nil) -> String {
    let cards = sections(devices) { card($0, formKey: formKey, error: $0.address.description == failedAddress ? error : nil, notice: $0.address.description == failedAddress ? notice : nil) }
    let empty = devices.isEmpty ? "<p data-empty-devices>No devices are available.</p>" : ""
    let hasTarget = devices.contains { $0.address.description == failedAddress }
    let banner = hasTarget ? "" : notice.map { "<p role=\"status\">" + escape($0) + "</p>" } ?? ""
    let unmatched = devices.contains { $0.address.description == failedAddress } ? nil : error
    let alert = unmatched.map { "<p role=\"alert\" class=\"error\">" + escape($0) + "</p>" } ?? ""
    let body = """
    <header><h1>Insteon network</h1><p id="live-updates" role="status"></p><p id="hub-status" role="status">\(hubNotice.map(escape) ?? "")</p></header>
    \(banner)\(alert)\(empty)<main class="devices">\(cards)</main>
    <footer><p><small>States are the last cached ones and can be stale. Read status asks a device. An acknowledged control is not a verified reading.</small></p>
    <p><a href="/">Refresh page</a></p><form method="post" action="/logout"><input type="hidden" name="formKey" value="\(escape(formKey))"><button type="submit">Sign out</button></form>
    <p><small>Local or encrypted private access. This service does not use the Hub's cloud connection.</small></p></footer>
    """
    return layout(title: "Insteon network", tab: .devices, script: true, body: body)
  }

  /// The scenes page. A scene the modem controls has On and Off; one a device controls runs only
  /// from that device.
  static func scenes(_ listing: SceneListing, devices: [ServiceDevice], newNumber: UInt8?, formKey: String, notice: String?, error: String?) -> String {
    let hidden = "<input type=\"hidden\" name=\"formKey\" value=\"" + escape(formKey) + "\">"
    func name(_ address: InsteonAddress) -> String {
      devices.first { $0.address == address }.map { device in
        device.name.map { name in device.room.map { name + ", " + $0 } ?? name } ?? title(of: device) + " " + address.description
      } ?? address.description
    }
    let rows = listing.scenes.map { scene in
      // A keypad can respond with several buttons: one entry for each device.
      var addresses: [InsteonAddress] = []
      for member in scene.members where !addresses.contains(member.address) { addresses.append(member.address) }
      let members = addresses.map(name)
      var controls = ""
      var from = ""
      switch scene.controller {
      case .modem where !members.isEmpty:
        func button(_ action: String, _ label: String) -> String {
          "<form method=\"post\" action=\"/scenes/" + String(scene.number) + "\">" + hidden + "<input type=\"hidden\" name=\"action\" value=\"" + action + "\"><button type=\"submit\">" + label + "</button></form>"
        }
        controls = "<div class=\"switch\">" + button("on", "On") + button("off", "Off") + "</div>"
      case .modem:
        break
      case let .device(address):
        from = "<p class=\"state\">Run from " + escape(name(address)) + "</p>"
      }
      let list = members.isEmpty ? "No devices" : members.joined(separator: "; ")
      let edit = scene.isWritable ? "<p><a href=\"/scenes/" + String(scene.number) + "/edit\">Change devices</a></p>" : ""
      return "<article><div class=\"row\"><div class=\"grow\"><h3>Scene " + String(scene.number) + "</h3><p class=\"state\">" + escape(list) + "</p>" + from + edit + "</div>" + controls + "</div></article>"
    }.joined(separator: "\n")
    let status = notice.map { "<p role=\"status\">" + escape($0) + "</p>" } ?? ""
    let alert = error.map { "<p role=\"alert\" class=\"error\">" + escape($0) + "</p>" } ?? ""
    let unread = !listing.unreadable.isEmpty || listing.isModemUnread
    let partial = listing.isWhole ? "" : "<p>" + (unread ? "Some devices haven't been read" : "Some links are incomplete") + ", so this list may be incomplete.</p>"
    let body = """
    <h1>Scenes</h1>\(status)\(alert)\(partial)
    \(listing.scenes.isEmpty ? "<p>No scenes are known yet.</p>" : rows)
    \(newNumber.map { "<p><a href=\"/scenes/" + String($0) + "/edit\">New scene</a></p>" } ?? "")
    <form method="post" action="/scenes">\(hidden)<p><button type="submit">Read scenes from devices</button></p></form>
    <p><small>Reading asks each device in turn and can take a few minutes. Nothing is changed.</small></p>
    """
    return layout(title: "Scenes", tab: .scenes, script: false, body: body)
  }

  /// A scene the modem controls: its devices, each with a way out, a way to add one, and what a chosen
  /// change would write with the form that agrees to it.
  static func sceneEditor(_ number: UInt8, listing: SceneListing, members: SceneDevices, devices: [ServiceDevice], plan: SceneMembershipPlan?, formKey: String, notice: String?, error: String?) -> String {
    let path = "/scenes/" + String(number) + "/edit"
    let hidden = "<input type=\"hidden\" name=\"formKey\" value=\"" + escape(formKey) + "\">"
    func name(_ address: InsteonAddress) -> String {
      devices.first { $0.address == address }.map { device in
        device.name.map { name in device.room.map { name + ", " + $0 } ?? name } ?? title(of: device) + " " + address.description
      } ?? address.description
    }
    func paragraph(_ text: String) -> String { "<p>" + escape(text) + "</p>" }
    var content = ""
    if let plan {
      let codes = Set(plan.warnings.map(\.code))
      if let refusal = plan.refusals.first {
        switch refusal.code {
        case .databaseNotCached: content += paragraph("The links haven't been read yet. Read the scenes from the devices on the Scenes page.")
        case .notIdentified: content += paragraph("This device hasn't been identified. Press Identify on its row under Devices.")
        default: content += paragraph("That change can't be made. " + (refusal.detail ?? "The links don't allow it."))
        }
      } else if plan.isEmpty {
        content += paragraph("Nothing to change.")
      } else {
        let deletes = plan.steps.filter(\.isRemoval).count
        let writes = plan.steps.filter { !$0.isRemoval && !$0.isEndMarker }.count
        if writes > 0 { content += paragraph("Writes " + String(writes) + (writes == 1 ? " link record." : " link records.")) }
        if deletes > 0 { content += paragraph("Deletes " + String(deletes) + (deletes == 1 ? " link record." : " link records.")) }
        if codes.contains(.unverifiedLinkData) { content += paragraph("The catalog doesn't say what one value of this link should be, so 0 is written. This is unverified.") }
        if plan.steps.contains(where: { $0.risks.contains(.rejectsModemOnceUnlinked) }) {
          content += paragraph("A device will stop answering the modem after this change. Controlling it again means linking it again with its SET button.")
        }
        content += paragraph("This can take a minute.")
        content += "<form method=\"post\" action=\"" + path + "\">" + hidden + "<input type=\"hidden\" name=\"planId\" value=\"" + escape(plan.id) + "\">"
          + "<label><input type=\"checkbox\" name=\"sure\" value=\"1\" required> Make this change</label><button type=\"submit\">Change scene</button></form>"
      }
      content += "<p><a href=\"" + path + "\">Cancel</a></p>"
    }
    let ofModem = listing.scenes.contains { $0.number == number && $0.controller == .modem }
    if !ofModem && listing.scenes.contains(where: { $0.number == number }) {
      content += paragraph("Another device controls this scene, so it can't be changed here.")
    } else if plan == nil {
      func row(_ address: InsteonAddress, _ note: String?, removes: Bool) -> String {
        let remove = removes ? "<a href=\"" + path + "?remove=" + escape(address.description) + "\">Remove from scene</a>" : ""
        return "<article><div class=\"row\"><div class=\"grow\"><h3>" + escape(name(address)) + "</h3>" + (note.map { "<p class=\"state\">" + escape($0) + "</p>" } ?? "") + "</div>" + remove + "</div></article>"
      }
      content += members.linked.map { row($0, nil, removes: true) }.joined()
      content += members.partlyLinked.map { row($0, "Only partly linked. Add it again to finish the link.", removes: true) }.joined()
      content += members.unread.map { row($0, "Its links haven't been read.", removes: false) }.joined()
      if members == SceneDevices() { content += paragraph("No devices yet.") }
      if !listing.unreadable.isEmpty || listing.isModemUnread { content += paragraph("Some devices haven't been read, so this list may be incomplete.") }
      // A device only partly linked stays here, so its link can be finished.
      let others = devices.filter { !members.linked.contains($0.address) && !members.unread.contains($0.address) && $0.canTurnOnAndOff }
      if !others.isEmpty {
        let options = others.map { "<option value=\"" + escape($0.address.description) + "\">" + escape(name($0.address)) + "</option>" }.joined()
        content += "<form method=\"get\" action=\"" + path + "\"><label>Add <select name=\"add\">" + options + "</select></label><button type=\"submit\">Add to scene</button></form>"
      }
    }
    let status = notice.map { "<p role=\"status\">" + escape($0) + "</p>" } ?? ""
    let alert = error.map { "<p role=\"alert\" class=\"error\">" + escape($0) + "</p>" } ?? ""
    let body = """
    <p><a href="/scenes">Scenes</a></p><h1>Scene \(number)</h1>\(status)\(alert)
    \(content)
    """
    return layout(title: "Scene " + String(number), tab: .scenes, script: false, body: body)
  }

  /// How the server is doing, and signing out.
  static func server(_ health: ServiceHealth, timeZone: TimeZone?, schedulesRead: Bool = true, formKey: String) -> String {
    func row(_ title: String, _ text: String) -> String { "<article><h3>" + escape(title) + "</h3><p class=\"state\">" + escape(text) + "</p></article>" }
    var content = row("Connection", health.modem.cause?.status ?? "Connected")
    let silent = health.unansweredDevices
    if silent > 0 { content += row("Devices", String(silent) + (silent == 1 ? " device didn't answer" : " devices didn't answer") + " the last time.") }
    if schedulesRead {
      content += row("Time zone", timeZone.map { $0.identifier + ", used for schedules." } ?? "The network's time zone isn't available on this computer, so schedules don't run.")
    } else {
      content += row("Schedules", "The saved schedules couldn't be read, so none run.")
    }
    if health.persistence == .failed { content += row("Storage", "The latest changes could not be saved. A restart before a later save works would lose them.") }
    let body = """
    <h1>Settings</h1>\(content)
    <form method="post" action="/logout"><input type="hidden" name="formKey" value="\(escape(formKey))"><p><button type="submit">Sign out</button></p></form>
    """
    return layout(title: "Settings", tab: .settings, script: false, body: body)
  }

  /// One device's settings. The control each one takes follows the kind the catalog gives it.
  static func settings(_ listing: DeviceSettingsListing?, address: InsteonAddress, device: ServiceDevice?, formKey: String, notice: String?, error: String?, changed: String? = nil) -> String {
    let path = "/devices/" + escape(address.description) + "/settings"
    let hidden = "<input type=\"hidden\" name=\"formKey\" value=\"" + escape(formKey) + "\">"
    func row(_ entry: DeviceSettingsReading.Entry) -> String {
      let setting = entry.setting
      let label = setting.label + (entry.button.map { ", button " + String($0) } ?? "")
      var fields = hidden + "<input type=\"hidden\" name=\"key\" value=\"" + escape(setting.key) + "\">"
      if let button = entry.button { fields += "<input type=\"hidden\" name=\"button\" value=\"" + String(button) + "\">" }
      // A name the catalog isn't sure of may not be what the write does, so the person says so first.
      let isUnsure = setting.verification == "inferred" || setting.verification == "conflicting"
      let confirm = isUnsure ? "<label><input type=\"checkbox\" name=\"sure\" value=\"1\" required> Change it anyway</label>" : ""
      func form(_ inside: String) -> String { "<form method=\"post\" action=\"" + path + "\">" + fields + confirm + inside + "</form>" }
      let name = "aria-label=\"" + escape(label) + "\""
      let save = "<button type=\"submit\">Save</button>"
      var control = ""
      if setting.isWritable {
        switch setting.control {
        case .toggle:
          control = "<div class=\"switch\">" + DeviceSettingsListing.toggleChoices.map { choice in
            let pressed = entry.text.map { " aria-pressed=\"" + String($0 == choice) + "\"" } ?? ""
            return form("<input type=\"hidden\" name=\"value\" value=\"" + choice + "\"><button type=\"submit\"" + pressed + ">" + choice + "</button>")
          }.joined() + "</div>"
        case let .choice(names):
          let unknown = entry.text.map(names.contains) == true ? "" : "<option value=\"\" selected disabled>Choose</option>"
          let options = names.map { "<option" + ($0 == entry.text ? " selected" : "") + ">" + escape($0) + "</option>" }.joined()
          control = form("<select name=\"value\" required " + name + ">" + unknown + options + "</select>" + save)
        case .buttons, .number, .byte:
          control = form("<input name=\"value\" value=\"" + escape(entry.text ?? "") + "\" maxlength=\"" + String(SettingInput.longestValue) + "\" autocomplete=\"off\" required " + name + ">" + save)
        case .reading:
          break
        }
      }
      let value = entry.text ?? "Not reported"
      func range(_ low: String, _ high: String, _ unit: String?) -> String { "Takes " + low + " to " + high + (unit.map { " " + $0 } ?? "") }
      var takes: String?
      if setting.isWritable {
        switch setting.control {
        case let .number(bounds?, unit): takes = range(String(format: "%g", bounds.lowerBound), String(format: "%g", bounds.upperBound), unit)
        case let .number(nil, unit): takes = unit.map { "In " + $0 }
        case let .byte(bounds?): takes = range(String(format: "0x%02X", bounds.lowerBound), String(format: "0x%02X", bounds.upperBound), nil)
        case .buttons: takes = "Button numbers, such as 1, 3"
        default: break
        }
      }
      let notes = [setting.summary, "Now: " + value, takes, isUnsure ? "Unverified: the catalog is not sure of this setting" : nil].compactMap { $0 }
      return "<article><h3>" + escape(label) + "</h3>" + notes.map { "<p class=\"state\">" + escape($0) + "</p>" }.joined() + control + "</article>"
    }
    let title = device.map { $0.name ?? Self.title(of: $0) } ?? address.description
    let entries = listing?.entries ?? []
    var content = entries.filter { !$0.setting.isAdvanced }.map(row).joined(separator: "\n")
    let advanced = entries.filter(\.setting.isAdvanced).map(row).joined(separator: "\n")
    // The setting just changed is in view, not behind a closed section.
    let open = entries.contains { $0.setting.isAdvanced && $0.setting.key == changed } ? " open" : ""
    if !advanced.isEmpty { content += "<details" + open + "><summary>Advanced</summary>" + advanced + "</details>" }
    if let listing, listing.entries.isEmpty { content = "<p>The catalog lists no settings for this device.</p>" }
    if listing?.deviceAnswered == false { content = "<p>The device didn't answer, so its values are unknown.</p>" + content }
    let status = notice.map { "<p role=\"status\">" + escape($0) + "</p>" } ?? ""
    let alert = error.map { "<p role=\"alert\" class=\"error\">" + escape($0) + "</p>" } ?? ""
    let body = """
    <p><a href="/#device-\(escape(address.description))">Devices</a></p><h1>\(escape(title)) settings</h1>\(status)\(alert)
    \(content)
    """
    return layout(title: "Device settings", tab: .devices, script: false, body: body)
  }

  /// What removing a device would delete, and the form that agrees to it; or, after that form, what
  /// came of it. `plan` is nil when there is a result to show or the plan couldn't be made.
  static func removal(_ plan: LinkPlan?, address: InsteonAddress, device: ServiceDevice?, cascade: Bool, formKey: String, notice: String?, error: String?, offersRead: Bool) -> String {
    let path = "/devices/" + escape(address.description) + "/remove"
    let hidden = "<input type=\"hidden\" name=\"formKey\" value=\"" + escape(formKey) + "\">"
    let kept = cascade ? "<input type=\"hidden\" name=\"cascade\" value=\"1\">" : ""
    func readForm(all: Bool) -> String {
      let extra = all ? "<input type=\"hidden\" name=\"all\" value=\"1\">" : ""
      return "<form method=\"post\" action=\"" + path + "/read\">" + hidden + kept + extra + "<button type=\"submit\">" + (all ? "Read every device's links" : "Read its links") + "</button></form>" + (all ? "<p class=\"state\">Reading every device can take a few minutes.</p>" : "")
    }
    func paragraph(_ text: String) -> String { "<p>" + escape(text) + "</p>" }
    func list(_ scenes: [LinkPlanScene]) -> String {
      (scenes.count == 1 ? "scene " : "scenes ") + scenes.map { String($0.number) }.joined(separator: ", ")
    }
    func records(_ count: Int, from owner: String) -> String {
      "Deletes " + String(count) + (count == 1 ? " link record" : " link records") + " from " + owner + "."
    }
    var content = ""
    var needsRead = offersRead
    var needsEvery = false
    if let plan {
      let codes = Set(plan.warnings.map(\.code))
      if codes.contains(.scenesMayBeIncomplete) {
        content += paragraph("Not every device's links could be read, so it may leave scenes that aren't listed here.")
        needsRead = true
        needsEvery = true
      }
      if codes.contains(.scenesMayIncludeHubLink) {
        content += paragraph("The catalog doesn't say how this device links, so a scene listed here may be its own link with the modem.")
      }
      if let refusal = plan.refusals.first {
        switch refusal.code {
        case .deviceInScenes:
          content += paragraph("This device is in " + list(plan.scenes) + ". Removing it can also take it out of the scenes the modem controls. Scenes another device controls stay as they are.")
            + "<p><a href=\"" + path + "?cascade=1\">Show what that would delete</a></p>"
        case .databaseNotCached:
          content += paragraph("The links haven't been read yet. Reading them changes nothing.")
          needsRead = true
        default:
          content += paragraph("It can't be removed here. " + (refusal.detail ?? "The links don't allow a safe removal."))
          needsRead = true
        }
      } else if plan.isEmpty {
        content += paragraph("The modem holds no link with this device, so there is nothing to remove.")
      } else {
        let modem = plan.steps.filter { $0.target == .modem }.count
        for (count, owner) in [(modem, "the modem"), (plan.steps.count - modem, "the device")] where count > 0 {
          content += paragraph(records(count, from: owner))
        }
        let removed = plan.scenes.filter(\.isRemoved), left = plan.scenes.filter { !$0.isRemoved }
        if !removed.isEmpty { content += paragraph("The device leaves " + list(removed) + ".") }
        if !left.isEmpty { content += paragraph("It stays in " + list(left) + ", which the modem doesn't control.") }
        if !plan.orphans.isEmpty { content += paragraph("Links to devices the modem doesn't know stay on the device.") }
        content += paragraph("To control it again, it has to be linked again. Removing can take a minute.")
        content += "<form method=\"post\" action=\"" + path + "\">" + hidden + kept + "<input type=\"hidden\" name=\"planId\" value=\"" + escape(plan.id ?? "") + "\">"
          + "<label><input type=\"checkbox\" name=\"sure\" value=\"1\" required> Delete these records</label><button type=\"submit\">Remove</button></form>"
      }
    }
    if needsRead { content += readForm(all: needsEvery) }
    // A result stands alone, so this asks what is left.
    if notice != nil { content += "<p><a href=\"" + path + "\">Check again</a></p>" }
    let title = device.map { $0.name ?? Self.title(of: $0) } ?? address.description
    let status = notice.map { "<p role=\"status\">" + escape($0) + "</p>" } ?? ""
    let alert = error.map { "<p role=\"alert\" class=\"error\">" + escape($0) + "</p>" } ?? ""
    let body = """
    <p><a href="/">Devices</a></p><h1>Remove \(escape(title))</h1>\(status)\(alert)
    \(content)
    """
    return layout(title: "Remove device", tab: .devices, script: false, body: body)
  }

  /// The schedules page. Times are in the network's time zone.
  static func schedules(_ entries: [ScheduleEntry], devices: [ServiceDevice], formKey: String, newID: String, timeZone: TimeZone?, loaded: Bool, error: String?) -> String {
    let hidden = "<input type=\"hidden\" name=\"formKey\" value=\"" + escape(formKey) + "\">"
    func deviceName(_ address: InsteonAddress) -> String {
      guard let device = devices.first(where: { $0.address == address }) else { return address.description }
      return device.name.map { name in device.room.map { name + ", " + $0 } ?? name } ?? title(of: device) + " " + address.description
    }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.dateFormat = "EEE MMM d, h:mm a"
    formatter.timeZone = timeZone
    let rows = entries.map { entry in
      let schedule = entry.schedule
      let action: String
      switch schedule.action.kind {
      case let .on(level): action = "Turn on " + deviceName(schedule.action.device) + (level.map { " at " + String($0) + "%" } ?? "")
      case .off: action = "Turn off " + deviceName(schedule.action.device)
      }
      let chosen = schedule.when.weekdays.count == scheduleDays.count ? "every day" : scheduleDays.filter { schedule.when.weekdays.contains($0.day) }.map(\.label).joined(separator: ", ")
      let next = !schedule.isEnabled ? "Disabled" : entry.nextRun.map { "Next: " + formatter.string(from: $0) } ?? "No run to come"
      let name = schedule.name == ScheduleWebsiteName.standard ? "" : "<p>" + escape(schedule.name) + "</p>"
      return "<article><h3>" + escape(action) + "</h3>" + name + "<p>" + escape(describe(schedule.when.time) + ", " + chosen) + "</p><small>" + escape(next) + "</small>"
        + "<form method=\"post\" action=\"/schedules/" + escape(schedule.id) + "/delete\">" + hidden + "<button type=\"submit\">Remove</button></form></article>"
    }.joined(separator: "\n")
    let options = devices.filter(\.canTurnOnAndOff).map { "<option value=\"" + escape($0.address.description) + "\">" + escape(deviceName($0.address)) + "</option>" }.joined()
    let boxes = scheduleDays.map { "<label><input type=\"checkbox\" name=\"" + $0.field + "\" value=\"1\" checked> " + $0.label + "</label>" }.joined(separator: " ")
    let form = options.isEmpty ? "<p>No device can be switched yet. Press Identify on a device first.</p>" : """
    <form method="post" action="/schedules">\(hidden)<input type="hidden" name="id" value="\(escape(newID))">
    <p><label>Turn <select name="action"><option value="on">on</option><option value="off">off</option></select></label> <label>device <select name="device">\(options)</select></label></p>
    <p><label>At <select name="kind"><option value="sunset">sunset</option><option value="sunrise">sunrise</option><option value="clock">a clock time</option></select></label> <label>Clock time <input type="time" name="time"></label> <label>Minutes after sunset or sunrise <input type="number" name="offsetMinutes" min="-720" max="720" step="1" placeholder="0"></label></p>
    <p><label>Level % (dimmers, on only) <input type="number" name="levelPercent" min="0" max="100" step="1"></label></p>
    <p>\(boxes)</p><button type="submit">Add schedule</button></form>
    """
    let alert = error.map { "<p role=\"alert\">" + escape($0) + "</p>" } ?? ""
    let zoneNote = timeZone.map { "Times are in " + $0.identifier + ". A run it was stopped for still happens up to 15 minutes late." } ?? "The network's time zone isn't available on this computer, so schedules don't run."
    let body = """
    <h1>Schedules</h1>\(alert)
    \(entries.isEmpty && loaded ? "<p>No schedules yet.</p>" : entries.isEmpty ? "" : "<h2>Your schedules</h2>" + rows)
    <h2>New schedule</h2>\(form)
    <p><small>\(escape(zoneNote))</small></p>
    """
    return layout(title: "Schedules", tab: .schedules, script: false, body: body)
  }

  private static func describe(_ time: DailyTime) -> String {
    func around(_ event: String, _ offset: Duration) -> String {
      let minutes = Int(offset.components.seconds) / 60
      if minutes == 0 { return "At " + event }
      return String(abs(minutes)) + " minutes " + (minutes < 0 ? "before " : "after ") + event
    }
    switch time {
    case let .clock(hour, minute):
      return "At " + String((hour + 11) % 12 + 1) + ":" + (minute < 10 ? "0" : "") + String(minute) + (hour < 12 ? " AM" : " PM")
    case let .sunrise(offset): return around("sunrise", offset)
    case let .sunset(offset): return around("sunset", offset)
    }
  }

  /// The sign-in form. Its field names and `autocomplete` values are what password managers look for.
  static func signIn(failed: Bool) -> String {
    let alert = failed ? "<p role=\"alert\">The user name or password is wrong.</p>" : ""
    return """
    <!doctype html>
    <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <title>Sign in to Insteon</title><style>
    :root{color-scheme:light dark;font-family:system-ui,sans-serif}body{max-width:22rem;margin:auto;padding:3rem 1.5rem;background:Canvas;color:CanvasText}
    label{display:block;margin:0 0 1rem}input,button{display:block;box-sizing:border-box;width:100%;font:inherit;min-height:2.8rem;border-radius:.4rem;padding:0 .6rem}button{cursor:pointer}
    </style></head><body><h1>Sign in</h1>\(alert)<form method="post" action="/login">
    <label>User name <input name="username" autocomplete="username" autocapitalize="none" value="insteon" required></label>
    <label>Password <input type="password" name="password" autocomplete="current-password" required autofocus></label>
    <button type="submit">Sign in</button></form></body></html>
    """
  }

  static func card(_ device: ServiceDevice, formKey: String, error: String? = nil, notice: String? = nil) -> String {
    let path = "/devices/" + escape(device.address.description)
    let hidden = "<input type=\"hidden\" name=\"formKey\" value=\"" + escape(formKey) + "\">"
    func form(_ action: String, _ label: String, extra: String = "", attributes: String = "") -> String {
      "<form method=\"post\" action=\"" + path + "\">" + hidden + "<input type=\"hidden\" name=\"action\" value=\"" + action + "\">" + extra + "<button type=\"submit\"" + attributes + ">" + label + "</button></form>"
    }
    // The row switches the device; everything else waits behind one disclosure.
    var toggle = ""
    var level = ""
    if device.canTurnOnAndOff {
      // An unknown state marks neither side, so neither is announced as not pressed.
      func pressed(_ on: Bool) -> String { device.value.map { " aria-pressed=\"" + String(($0 > 0) == on) + "\"" } ?? "" }
      toggle = "<div class=\"switch\">" + form("on", "On", attributes: pressed(true)) + form("off", "Off", attributes: pressed(false)) + "</div>"
      if device.canDim {
        level = form("on", "Set level", extra: "<label>Level % <input type=\"number\" name=\"levelPercent\" min=\"0\" max=\"100\" step=\"1\" required></label>")
      }
    }
    let value: String
    if let byte = device.value {
      value = device.canDim ? String(LightLevel.percent(level: byte)) + "%" : "value " + String(byte)
    } else {
      value = "unknown"
    }
    let summary = device.value.map { byte in !device.canTurnOnAndOff ? value : byte == 0 ? "Off" : device.canDim ? "On, " + value : "On" } ?? "State unknown"
    let answered = device.lastAnsweredAt.map { ISO8601DateFormatter().string(from: $0) } ?? "unknown"
    let alert = error.map { "<p role=\"alert\" class=\"error\">" + escape($0) + "</p>" } ?? ""
    let status = notice.map { "<p role=\"status\">" + escape($0) + "</p>" } ?? ""
    func field(_ label: String, _ name: String, _ text: String?) -> String {
      "<label>" + label + " <input name=\"" + name + "\" maxlength=\"" + String(DeviceLabel.longestLength) + "\" value=\"" + escape(text ?? "") + "\" autocomplete=\"off\"></label>"
    }
    let naming = "<p>" + (device.name == nil ? "Name this device" : "Rename") + "</p><form method=\"post\" action=\"" + path + "/label\">" + hidden + field("Name", "name", device.name) + field("Room", "room", device.room) + "<button type=\"submit\">Save</button></form>"
    // A named device still says what it is.
    let product = device.name == nil ? "" : escape(title(of: device)) + " "
    let room = device.room.map { "<p>" + escape($0) + "</p>" } ?? ""
    return """
    <article id="device-\(escape(device.address.description))" data-device-card data-heading="\(escape(section(of: device).heading))" data-order="\(escape(section(of: device).order))"><div class="row"><div class="grow"><h3>\(escape(device.name ?? title(of: device)))</h3><p class="state">\(escape(summary))</p></div>\(toggle)</div>
    <details\(error == nil ? "" : " open")><summary>More</summary>\(room)\(product)<code>\(escape(device.address.description))</code>
    <p>Cached: \(escape(value))</p><small>Last answered: \(escape(answered))</small>\(level)<p><a href=\"\(path)/settings\">Settings</a></p><p><a href=\"\(path)/remove\">Remove device</a></p>\(form("status", "Read status"))\(form("identify", "Identify"))\(naming)</details><div data-feedback>\(alert)\(status)</div></article>
    """
  }

  /// The product's name; for a device the catalog has no product for, whether the service has identified it.
  private static func title(of device: ServiceDevice) -> String {
    device.productName ?? (device.isIdentified ? "Unknown product" : "Unidentified device")
  }

  private static func escape(_ value: String) -> String {
    value.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;").replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;").replacingOccurrences(of: "'", with: "&#39;")
  }
}
