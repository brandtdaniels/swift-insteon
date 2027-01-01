import Foundation
import InsteonScheduling
import InsteonService
import InsteonProtocol

/// Swift-rendered pages and device fragments, enhanced by a local browser helper.
enum HTMLRenderer {
  /// The pages a person moves between with the tabs.
  private enum Tab: String, CaseIterable {
    case devices = "Devices", schedules = "Schedules"
    var path: String { self == .devices ? "/" : "/schedules" }
  }

  /// The plain style every page uses: flat full-width rows with dividers, and controls that look
  /// the same on every platform.
  private static let style = """
    :root{color-scheme:light dark;font-family:system-ui,sans-serif}body{margin:0;background:Canvas;color:CanvasText;line-height:1.4}
    nav{display:flex;max-width:40rem;margin:auto;border-bottom:1px solid GrayText}nav a{flex:1;text-align:center;padding:.9rem .3rem .7rem;border-bottom:3px solid transparent;color:GrayText;text-decoration:none}
    nav a[aria-current]{border-bottom-color:LinkText;color:LinkText}
    .page{max-width:40rem;margin:auto;padding:1rem}h1{font-size:1.2rem;margin:0 0 .5rem}h2{font-size:1rem;font-weight:500;margin:0}
    h3{font-size:.9rem;margin:1.2rem 0 0;padding-bottom:.3rem;border-bottom:2px solid}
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

  /// The devices under their rooms, then those with no room, then those that never answered.
  private static func sections(_ devices: [ServiceDevice], card: (ServiceDevice) -> String) -> String {
    let answering = devices.filter(\.hasAnswered)
    let rooms = Set(answering.compactMap(\.room)).sorted()
    var sections = rooms.map { room in (room, answering.filter { $0.room == room }) }
    sections.append((rooms.isEmpty ? "All devices" : "Other devices", answering.filter { $0.room == nil }))
    sections.append(("Never answered", devices.filter { !$0.hasAnswered }))
    return sections.filter { !$0.1.isEmpty }.map { heading, members in
      "<section><h3>" + escape(heading) + "</h3>" + members.map(card).joined(separator: "\n") + "</section>"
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
      return "<article><h2>" + escape(action) + "</h2>" + name + "<p>" + escape(describe(schedule.when.time) + ", " + chosen) + "</p><small>" + escape(next) + "</small>"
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
    \(entries.isEmpty && loaded ? "<p>No schedules yet.</p>" : rows)
    <h3>New schedule</h3>\(form)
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
      func pressed(_ on: Bool) -> String { " aria-pressed=\"" + String(device.value.map { ($0 > 0) == on } ?? false) + "\"" }
      toggle = "<div class=\"switch\">" + form("on", "On", attributes: pressed(true)) + form("off", "Off", attributes: pressed(false)) + "</div>"
      if device.canDim {
        level = form("on", "Set level", extra: "<label>Level % <input type=\"number\" name=\"levelPercent\" min=\"0\" max=\"100\" step=\"1\" placeholder=\"100\"></label>")
      }
    }
    let value: String
    if let byte = device.value {
      value = device.canDim ? String(LightLevel.percent(level: byte)) + "%" : "value " + String(byte)
    } else {
      value = "unknown"
    }
    let summary = device.value.map { byte in byte == 0 ? "Off" : device.canDim ? "On, " + value : device.canTurnOnAndOff ? "On" : value } ?? "State unknown"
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
    <article id="device-\(escape(device.address.description))" data-device-card><div class="row"><div class="grow"><h2>\(escape(device.name ?? title(of: device)))</h2><p class="state">\(escape(summary))</p></div>\(toggle)</div>
    <details><summary>More</summary>\(room)\(product)<code>\(escape(device.address.description))</code>
    <p>Cached: \(escape(value))</p><small>Last answered: \(escape(answered))</small>\(level)\(form("status", "Read status"))\(form("identify", "Identify"))\(naming)</details><div data-feedback>\(alert)\(status)</div></article>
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
