import Foundation
import InsteonScheduling
import InsteonService
import InsteonProtocol

/// Swift-rendered pages and device fragments, enhanced by a local browser helper.
enum HTMLRenderer {
  static func page(devices: [ServiceDevice], formKey: String, notice: String? = nil, error: String? = nil, failedAddress: String? = nil, hubNotice: String? = nil) -> String {
    let cards = devices.map { card($0, formKey: formKey, error: $0.address.description == failedAddress ? error : nil, notice: $0.address.description == failedAddress ? notice : nil) }.joined(separator: "\n")
    let empty = devices.isEmpty ? "<p data-empty-devices>No devices are available.</p>" : ""
    let hasTarget = devices.contains { $0.address.description == failedAddress }
    let banner = hasTarget ? "" : notice.map { "<p role=\"status\">" + escape($0) + "</p>" } ?? ""
    let unmatched = devices.contains { $0.address.description == failedAddress } ? nil : error
    let alert = unmatched.map { "<p role=\"alert\" class=\"error\">" + escape($0) + "</p>" } ?? ""
    return """
    <!doctype html>
    <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <script src="/controls.js" defer></script>
    <title>Insteon network</title><style>
    :root{color-scheme:light dark;font-family:system-ui,sans-serif}body{max-width:58rem;margin:auto;padding:1.5rem;background:Canvas;color:CanvasText}
    h1{margin-bottom:.4rem}header{margin-bottom:2rem}.devices{display:grid;grid-template-columns:repeat(auto-fit,minmax(min(100%,22rem),1fr));gap:1rem}
    article{border:1px solid GrayText;border-radius:.8rem;padding:1.2rem}h2{margin-top:0;font-size:1.15rem}small{display:block;margin:.6rem 0;color:GrayText}
    .error{border-inline-start:.25rem solid;padding:.75rem;background:Canvas;color:CanvasText}article:target{outline:2px solid Highlight;outline-offset:3px}
    article[aria-busy=true]{opacity:.7}
    #live-updates{min-height:2.5em}
    form{display:inline-flex;align-items:center;gap:.5rem;flex-wrap:wrap;margin:.3rem .3rem .3rem 0}button,input{font:inherit;min-height:2.8rem;border-radius:.4rem}
    button{padding:.4rem 1rem;cursor:pointer}input[type=number]{width:5rem;padding:0 .5rem}a{color:LinkText}footer{margin-top:2rem}
    </style></head><body><header><h1>Insteon network</h1><p>Your Insteon service</p>
    <p>Cached values can be stale. Use Read status to ask a device. An acknowledged control is not a verified status reading.</p><a href="/">Refresh page</a> <a href="/schedules">Schedules</a><form method="post" action="/logout"><input type="hidden" name="formKey" value="\(escape(formKey))"><button type="submit">Sign out</button></form><p id="live-updates" role="status"></p><p id="hub-status" role="status">\(hubNotice.map(escape) ?? "")</p></header>
    \(banner)\(alert)\(empty)<main class="devices">\(cards)</main><footer><small>Local or encrypted private access. This service does not use the Hub's cloud connection.</small></footer></body></html>
    """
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
    return """
    <!doctype html>
    <html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1">
    <title>Schedules</title><style>
    :root{color-scheme:light dark;font-family:system-ui,sans-serif}body{max-width:40rem;margin:auto;padding:1.5rem;background:Canvas;color:CanvasText}
    article{border:1px solid GrayText;border-radius:.8rem;padding:1.2rem;margin:0 0 1rem}h2{margin-top:0;font-size:1.15rem}small{display:block;margin:.6rem 0;color:GrayText}
    button,input,select{font:inherit;min-height:2.6rem;border-radius:.4rem}input[type=number]{width:6rem}input[type=checkbox]{min-height:0}a{color:LinkText}
    </style></head><body><h1>Schedules</h1><p><a href="/">Devices</a></p>\(alert)
    \(entries.isEmpty && loaded ? "<p>No schedules yet.</p>" : rows)
    <h2>New schedule</h2>\(form)
    <p><small>\(escape(zoneNote))</small></p></body></html>
    """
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
    func form(_ action: String, _ label: String, extra: String = "") -> String {
      "<form method=\"post\" action=\"" + path + "\">" + hidden + "<input type=\"hidden\" name=\"action\" value=\"" + action + "\">" + extra + "<button type=\"submit\">" + label + "</button></form>"
    }
    var controls = form("identify", "Identify") + form("status", "Read status")
    if device.canTurnOnAndOff {
      let level = device.canDim ? "<label>Level % <input type=\"number\" name=\"levelPercent\" min=\"0\" max=\"100\" step=\"1\" placeholder=\"100\"></label>" : ""
      controls += form("on", "On", extra: level) + form("off", "Off")
    }
    let value: String
    if let byte = device.value {
      value = device.canDim ? String(LightLevel.percent(level: byte)) + "%" : "value " + String(byte)
    } else {
      value = "unknown"
    }
    let answered = device.lastAnsweredAt.map { ISO8601DateFormatter().string(from: $0) } ?? "unknown"
    let alert = error.map { "<p role=\"alert\" class=\"error\">" + escape($0) + "</p>" } ?? ""
    let status = notice.map { "<p role=\"status\">" + escape($0) + "</p>" } ?? ""
    func field(_ label: String, _ name: String, _ text: String?) -> String {
      "<label>" + label + " <input name=\"" + name + "\" maxlength=\"" + String(DeviceLabel.longestLength) + "\" value=\"" + escape(text ?? "") + "\" autocomplete=\"off\"></label>"
    }
    let naming = "<details><summary>" + (device.name == nil ? "Name this device" : "Rename") + "</summary><form method=\"post\" action=\"" + path + "/label\">" + hidden + field("Name", "name", device.name) + field("Room", "room", device.room) + "<button type=\"submit\">Save</button></form></details>"
    // A named device still says what it is.
    let product = device.name == nil ? "" : escape(title(of: device)) + " "
    let room = device.room.map { "<p>" + escape($0) + "</p>" } ?? ""
    return """
    <article id="device-\(escape(device.address.description))" data-device-card><h2>\(escape(device.name ?? title(of: device)))</h2>\(room)\(product)<code>\(escape(device.address.description))</code>
    <p>Cached: \(escape(value))</p><small>Last answered: \(escape(answered))</small>\(controls)\(naming)<div data-feedback>\(alert)\(status)</div></article>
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
