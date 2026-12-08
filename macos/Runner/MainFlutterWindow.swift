import Cocoa
import FlutterMacOS
import Network
import WebKit

class MainFlutterWindow: NSWindow {
  private var activeAuthController: GarminWebAuthController?
  private var lanDiscoveryManager: AnyObject?

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    self.contentViewController = flutterViewController

    var windowFrame = self.frame
    windowFrame.size = NSSize(width: 1400, height: 900)
    self.setFrame(windowFrame, display: true)
    self.minSize = NSSize(width: 1100, height: 750)
    self.title = "Pulse Training"
    self.titleVisibility = .hidden
    self.titlebarAppearsTransparent = true
    self.styleMask.insert(.fullSizeContentView)

    let authChannel = FlutterMethodChannel(
      name: "com.pulse.training/garmin_auth",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    authChannel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(FlutterError(code: "UNAVAILABLE", message: "Main window unavailable.", details: nil))
        return
      }
      if call.method == "signInWithWebView" {
        let args = call.arguments as? [String: Any]
        let domain = (args?["domain"] as? String) ?? "garmin.com"
        self.presentGarminWebSignIn(domain: domain, result: result)
      } else {
        result(FlutterMethodNotImplemented)
      }
    }

    let lanChannel = FlutterMethodChannel(
      name: "com.pulse.training/lan_discovery",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    if #available(macOS 10.15, *) {
      let lanManager = LanDiscoveryManager(channel: lanChannel)
      self.lanDiscoveryManager = lanManager
      lanChannel.setMethodCallHandler { [weak lanManager] call, result in
        guard let lanManager = lanManager else {
          result(FlutterError(code: "UNAVAILABLE", message: "LAN discovery unavailable.", details: nil))
          return
        }
        lanManager.handle(call: call, result: result)
      }
    } else {
      lanChannel.setMethodCallHandler { _, result in
        result(FlutterError(code: "UNSUPPORTED", message: "LAN discovery requires macOS 10.15 or later.", details: nil))
      }
    }

    RegisterGeneratedPlugins(registry: flutterViewController)

    super.awakeFromNib()
  }

  private func presentGarminWebSignIn(domain: String, result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      self.activeAuthController?.cancelAndClose()
      let controller = GarminWebAuthController(domain: domain, parentWindow: self) { [weak self] outcome in
        self?.activeAuthController = nil
        switch outcome {
        case .success(let ticket):
          result(ticket)
        case .cancelled:
          result(FlutterError(code: "CANCELLED", message: "Sign-in was cancelled.", details: nil))
        case .failure(let message):
          result(FlutterError(code: "AUTH_ERROR", message: message, details: nil))
        }
      }
      self.activeAuthController = controller
      controller.show()
    }
  }
}

private enum GarminWebAuthOutcome {
  case success(String)
  case cancelled
  case failure(String)
}

private class GarminWebAuthController: NSObject, WKNavigationDelegate, NSWindowDelegate {
  private let domain: String
  private weak var parentWindow: NSWindow?
  private var completion: ((GarminWebAuthOutcome) -> Void)?
  private var authWindow: NSWindow?
  private var webView: WKWebView?
  private var finished = false

  init(domain: String, parentWindow: NSWindow, completion: @escaping (GarminWebAuthOutcome) -> Void) {
    self.domain = domain
    self.parentWindow = parentWindow
    self.completion = completion
    super.init()
  }

  func show() {
    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()

    let webView = WKWebView(frame: NSRect(x: 0, y: 0, width: 480, height: 680), configuration: config)
    webView.navigationDelegate = self
    self.webView = webView

    let window = NSWindow(
      contentRect: NSRect(x: 0, y: 0, width: 480, height: 680),
      styleMask: [.titled, .closable, .resizable],
      backing: .buffered,
      defer: false
    )
    window.title = "Sign in to Garmin Connect"
    window.contentView = webView
    window.delegate = self
    window.isReleasedWhenClosed = false
    window.minSize = NSSize(width: 420, height: 560)
    self.authWindow = window

    let ssoEmbed = "https://sso.\(domain)/sso/embed"
    guard var comps = URLComponents(string: "https://sso.\(domain)/sso/signin") else {
      finish(.failure("Invalid Garmin sign-in URL."))
      return
    }
    comps.queryItems = [
      URLQueryItem(name: "id", value: "gauth-widget"),
      URLQueryItem(name: "embedWidget", value: "true"),
      URLQueryItem(name: "gauthHost", value: ssoEmbed),
      URLQueryItem(name: "service", value: ssoEmbed),
      URLQueryItem(name: "source", value: ssoEmbed),
      URLQueryItem(name: "redirectAfterAccountLoginUrl", value: ssoEmbed),
      URLQueryItem(name: "redirectAfterAccountCreationUrl", value: ssoEmbed),
    ]

    if let url = comps.url {
      webView.load(URLRequest(url: url))
    } else {
      finish(.failure("Invalid Garmin sign-in URL."))
      return
    }

    if let parent = parentWindow {
      let parentFrame = parent.frame
      let x = parentFrame.origin.x + (parentFrame.size.width - 480) / 2
      let y = parentFrame.origin.y + (parentFrame.size.height - 680) / 2
      window.setFrameOrigin(NSPoint(x: x, y: y))
    } else {
      window.center()
    }
    window.makeKeyAndOrderFront(nil)
  }

  func cancelAndClose() {
    finish(.cancelled)
  }

  private func extractTicket(from text: String) -> String? {
    let unescaped = text.replacingOccurrences(of: "\\/", with: "/")
    guard let regex = try? NSRegularExpression(pattern: "ticket=(ST-[A-Za-z0-9._\\-]+)", options: []) else {
      return nil
    }
    let nsRange = NSRange(unescaped.startIndex..<unescaped.endIndex, in: unescaped)
    guard let match = regex.firstMatch(in: unescaped, options: [], range: nsRange),
          match.numberOfRanges > 1,
          let range = Range(match.range(at: 1), in: unescaped) else {
      return nil
    }
    return String(unescaped[range])
  }

  private func finish(_ outcome: GarminWebAuthOutcome) {
    guard !finished else { return }
    finished = true
    let cb = completion
    completion = nil
    authWindow?.delegate = nil
    authWindow?.close()
    authWindow = nil
    webView?.navigationDelegate = nil
    webView = nil
    cb?(outcome)
  }

  func webView(
    _ webView: WKWebView,
    decidePolicyFor navigationAction: WKNavigationAction,
    decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
  ) {
    if let urlString = navigationAction.request.url?.absoluteString,
       let ticket = extractTicket(from: urlString) {
      decisionHandler(.cancel)
      finish(.success(ticket))
      return
    }
    decisionHandler(.allow)
  }

  func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
    if let urlString = webView.url?.absoluteString,
       let ticket = extractTicket(from: urlString) {
      finish(.success(ticket))
      return
    }

    webView.evaluateJavaScript("document.documentElement ? document.documentElement.innerHTML : ''") { [weak self] value, _ in
      guard let self = self, !self.finished, let html = value as? String else { return }
      if let ticket = self.extractTicket(from: html) {
        self.finish(.success(ticket))
      }
    }
  }

  func windowWillClose(_ notification: Notification) {
    finish(.cancelled)
  }
}

@available(macOS 10.15, *)
private final class LanDiscoveryManager: NSObject, NetServiceDelegate, NetServiceBrowserDelegate {
  private static let serviceType = "_pulse-sync._tcp."

  private let channel: FlutterMethodChannel
  private var publishedService: NetService?
  private var browser: NetServiceBrowser?
  private var localDeviceId: String?
  private var localServiceName: String?
  private var resolvingServices: [String: NetService] = [:]
  private var serviceDeviceIds: [String: String] = [:]

  init(channel: FlutterMethodChannel) {
    self.channel = channel
    super.init()
  }

  func handle(call: FlutterMethodCall, result: @escaping FlutterResult) {
    switch call.method {
    case "getDeviceName":
      let name = Host.current().localizedName ?? ProcessInfo.processInfo.hostName
      DispatchQueue.main.async {
        result(name)
      }
    case "startAdvertising":
      let args = call.arguments as? [String: Any] ?? [:]
      startAdvertising(args: args, result: result)
    case "stopAdvertising":
      stopAdvertising(result: result)
    case "startBrowsing":
      startBrowsing(result: result)
    case "stopBrowsing":
      stopBrowsing(result: result)
    default:
      result(FlutterMethodNotImplemented)
    }
  }

  private func startAdvertising(args: [String: Any], result: @escaping FlutterResult) {
    guard let deviceId = args["deviceId"] as? String, !deviceId.isEmpty,
          let deviceName = args["deviceName"] as? String,
          let platform = args["platform"] as? String,
          let port = (args["port"] as? NSNumber)?.intValue ?? (args["port"] as? Int),
          let appVersion = args["appVersion"] as? String else {
      result(FlutterError(code: "INVALID_ARGS", message: "Missing advertising parameters.", details: nil))
      return
    }

    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.publishedService?.stop()
      self.publishedService?.delegate = nil
      self.publishedService = nil

      let serviceName = "Pulse-\(deviceId.prefix(8))"
      self.localDeviceId = deviceId
      self.localServiceName = serviceName

      let service = NetService(
        domain: "local.",
        type: Self.serviceType,
        name: serviceName,
        port: Int32(port)
      )
      service.includesPeerToPeer = true
      var txtDict: [String: Data] = [:]
      txtDict["deviceId"] = deviceId.data(using: .utf8) ?? Data()
      txtDict["deviceName"] = deviceName.data(using: .utf8) ?? Data()
      txtDict["platform"] = platform.data(using: .utf8) ?? Data()
      txtDict["port"] = "\(port)".data(using: .utf8) ?? Data()
      txtDict["appVersion"] = appVersion.data(using: .utf8) ?? Data()
      service.setTXTRecord(NetService.data(fromTXTRecord: txtDict))
      service.delegate = self
      service.schedule(in: .main, forMode: .common)
      service.publish()
      self.publishedService = service

      result(true)
    }
  }

  private func stopAdvertising(result: @escaping FlutterResult) {
    DispatchQueue.main.async { [weak self] in
      self?.publishedService?.stop()
      self?.publishedService?.delegate = nil
      self?.publishedService = nil
      self?.localDeviceId = nil
      self?.localServiceName = nil
      result(true)
    }
  }

  private func startBrowsing(result: @escaping FlutterResult) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      self.stopBrowsingInternal()

      let browser = NetServiceBrowser()
      browser.includesPeerToPeer = true
      browser.delegate = self
      browser.schedule(in: .main, forMode: .common)
      browser.searchForServices(ofType: Self.serviceType, inDomain: "local.")
      self.browser = browser

      result(true)
    }
  }

  private func stopBrowsing(result: @escaping FlutterResult) {
    DispatchQueue.main.async { [weak self] in
      self?.stopBrowsingInternal()
      result(true)
    }
  }

  private func stopBrowsingInternal() {
    browser?.stop()
    browser?.delegate = nil
    browser = nil
    for (_, svc) in resolvingServices {
      svc.stop()
      svc.delegate = nil
    }
    resolvingServices.removeAll()
    serviceDeviceIds.removeAll()
  }

  // MARK: - NetServiceBrowserDelegate

  func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
    if let localName = localServiceName, service.name == localName {
      return
    }
    resolvingServices[service.name]?.stop()
    resolvingServices[service.name] = service
    service.delegate = self
    service.schedule(in: .main, forMode: .common)
    service.resolve(withTimeout: 8.0)
  }

  func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
    if let localName = localServiceName, service.name == localName {
      return
    }
    resolvingServices.removeValue(forKey: service.name)?.stop()
    let deviceId = serviceDeviceIds.removeValue(forKey: service.name) ?? service.name
    if let localId = localDeviceId, deviceId == localId {
      return
    }
    channel.invokeMethod("onPeerLost", arguments: [
      "deviceId": deviceId,
      "deviceName": service.name,
    ])
  }

  // MARK: - NetServiceDelegate

  func netServiceDidResolveAddress(_ sender: NetService) {
    let txt = parseTxtRecord(sender.txtRecordData())
    let deviceId = txt["deviceId"] ?? sender.name
    if let localId = localDeviceId, deviceId == localId {
      return
    }
    guard let hostString = extractIPv4Address(from: sender.addresses) else {
      return
    }
    let port = Int(txt["port"] ?? "") ?? sender.port
    guard port > 0 else { return }

    serviceDeviceIds[sender.name] = deviceId
    let payload: [String: Any] = [
      "deviceId": deviceId,
      "deviceName": txt["deviceName"] ?? sender.name,
      "platform": txt["platform"] ?? "unknown",
      "host": hostString,
      "port": port,
      "appVersion": txt["appVersion"] ?? "",
    ]
    channel.invokeMethod("onPeerFound", arguments: payload)
  }

  func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
    resolvingServices.removeValue(forKey: sender.name)
  }

  private func parseTxtRecord(_ data: Data?) -> [String: String] {
    guard let data = data else { return [:] }
    let rawDict = NetService.dictionary(fromTXTRecord: data)
    var out: [String: String] = [:]
    for (key, value) in rawDict {
      if let str = String(data: value, encoding: .utf8) {
        out[key] = str
      }
    }
    return out
  }

  private func extractIPv4Address(from addresses: [Data]?) -> String? {
    guard let addresses = addresses else { return nil }
    for addrData in addresses {
      var ipString: String?
      addrData.withUnsafeBytes { rawPtr in
        guard let baseAddr = rawPtr.baseAddress else { return }
        let sockaddrPtr = baseAddr.assumingMemoryBound(to: sockaddr.self)
        if sockaddrPtr.pointee.sa_family == sa_family_t(AF_INET) {
          var sin = baseAddr.assumingMemoryBound(to: sockaddr_in.self).pointee
          var buffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
          if inet_ntop(AF_INET, &sin.sin_addr, &buffer, socklen_t(INET_ADDRSTRLEN)) != nil {
            let candidate = String(cString: buffer)
            if !candidate.isEmpty && !candidate.hasPrefix("127.") {
              ipString = candidate
            }
          }
        }
      }
      if let found = ipString {
        return found
      }
    }
    return nil
  }
}
