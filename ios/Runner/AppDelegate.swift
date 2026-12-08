import Flutter
import Network
import UIKit
import WebKit

@UIApplicationMain
@objc class AppDelegate: FlutterAppDelegate {
  private var activeAuthController: GarminWebAuthViewController?
  private var lanDiscoveryManager: LanDiscoveryManager?

  override func application(
    _ application: UIApplication,
    didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?
  ) -> Bool {
    GeneratedPluginRegistrant.register(with: self)

    if let controller = window?.rootViewController as? FlutterViewController {
      let messenger = controller.binaryMessenger

      let urlChannel = FlutterMethodChannel(
        name: "com.pulse.training/url_opener",
        binaryMessenger: messenger
      )
      urlChannel.setMethodCallHandler { call, result in
        guard call.method == "openUrl" else {
          result(FlutterMethodNotImplemented)
          return
        }
        let args = call.arguments as? [String: Any]
        guard let urlString = args?["url"] as? String,
              let url = URL(string: urlString.trimmingCharacters(in: .whitespacesAndNewlines)),
              url.scheme?.lowercased() == "https",
              url.host?.isEmpty == false else {
          result(FlutterError(code: "INVALID_URL", message: "Only valid https:// URLs are supported.", details: nil))
          return
        }
        DispatchQueue.main.async {
          UIApplication.shared.open(url, options: [:]) { success in
            result(success)
          }
        }
      }

      let authChannel = FlutterMethodChannel(
        name: "com.pulse.training/garmin_auth",
        binaryMessenger: messenger
      )
      authChannel.setMethodCallHandler { [weak self] call, result in
        guard let self = self else {
          result(FlutterError(code: "UNAVAILABLE", message: "AppDelegate unavailable.", details: nil))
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
        binaryMessenger: messenger
      )
      let lanManager = LanDiscoveryManager(channel: lanChannel)
      self.lanDiscoveryManager = lanManager
      lanChannel.setMethodCallHandler { [weak lanManager] call, result in
        guard let lanManager = lanManager else {
          result(FlutterError(code: "UNAVAILABLE", message: "LAN discovery unavailable.", details: nil))
          return
        }
        lanManager.handle(call: call, result: result)
      }
    }

    return super.application(application, didFinishLaunchingWithOptions: launchOptions)
  }

  private func presentGarminWebSignIn(domain: String, result: @escaping FlutterResult) {
    DispatchQueue.main.async {
      guard let rootVC = self.window?.rootViewController else {
        result(FlutterError(code: "UNAVAILABLE", message: "Root view controller unavailable.", details: nil))
        return
      }
      self.activeAuthController?.cancelAndClose(animated: false)

      let authVC = GarminWebAuthViewController(domain: domain) { [weak self] outcome in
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
      self.activeAuthController = authVC

      let navController = UINavigationController(rootViewController: authVC)
      navController.modalPresentationStyle = .pageSheet
      navController.presentationController?.delegate = authVC

      var presenter: UIViewController = rootVC
      while let presented = presenter.presentedViewController {
        presenter = presented
      }
      presenter.present(navController, animated: true)
    }
  }
}

private enum GarminWebAuthOutcome {
  case success(String)
  case cancelled
  case failure(String)
}

private class GarminWebAuthViewController: UIViewController, WKNavigationDelegate, UIAdaptivePresentationControllerDelegate {
  private let domain: String
  private var completion: ((GarminWebAuthOutcome) -> Void)?
  private var webView: WKWebView?
  private var finished = false

  init(domain: String, completion: @escaping (GarminWebAuthOutcome) -> Void) {
    self.domain = domain
    self.completion = completion
    super.init(nibName: nil, bundle: nil)
  }

  required init?(coder: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    title = "Sign in to Garmin Connect"
    view.backgroundColor = .systemBackground

    navigationItem.leftBarButtonItem = UIBarButtonItem(
      barButtonSystemItem: .cancel,
      target: self,
      action: #selector(handleCancelTap)
    )

    let config = WKWebViewConfiguration()
    config.websiteDataStore = .nonPersistent()

    let webView = WKWebView(frame: .zero, configuration: config)
    webView.translatesAutoresizingMaskIntoConstraints = false
    webView.navigationDelegate = self
    view.addSubview(webView)

    NSLayoutConstraint.activate([
      webView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
      webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
    self.webView = webView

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
    }
  }

  @objc private func handleCancelTap() {
    finish(.cancelled)
  }

  func cancelAndClose(animated: Bool = true) {
    finish(.cancelled, animated: animated)
  }

  func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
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

  private func finish(_ outcome: GarminWebAuthOutcome, animated: Bool = true) {
    guard !finished else { return }
    finished = true
    let cb = completion
    completion = nil
    webView?.navigationDelegate = nil
    webView = nil
    if presentingViewController != nil || navigationController?.presentingViewController != nil {
      dismiss(animated: animated) {
        cb?(outcome)
      }
    } else {
      cb?(outcome)
    }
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
}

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
      DispatchQueue.main.async {
        result(UIDevice.current.name)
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

      // Return immediately so iOS Local Network permission prompt never blocks browsing.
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
