import Foundation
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
    <p>Cached values can be stale. Use Read status to ask a device. An acknowledged control is not a verified status reading.</p><a href="/">Refresh page</a><form method="post" action="/logout"><button type="submit">Sign out</button></form><p id="live-updates" role="status"></p><p id="hub-status" role="status">\(hubNotice.map(escape) ?? "")</p></header>
    \(banner)\(alert)\(empty)<main class="devices">\(cards)</main><footer><small>Local or encrypted private access. This service does not use the Hub's cloud connection.</small></footer></body></html>
    """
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
