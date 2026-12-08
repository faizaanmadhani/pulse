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

private final class LanDiscoveryManager {
  private static let serviceType = "_pulse-sync._tcp"

  private let channel: FlutterMethodChannel
  private let queue = DispatchQueue(label: "com.pulse.training.lan_discovery")
  private var listener: NWListener?
  private var browser: NWBrowser?
  private var localDeviceId: String?
  private var pendingConnections: [ObjectIdentifier: NWConnection] = [:]
  private var endpointDeviceIds: [String: String] = [:]

  init(channel: FlutterMethodChannel) {
    self.channel = channel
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

    queue.async { [weak self] in
      guard let self = self else { return }
      self.listener?.cancel()
      self.listener = nil
      self.localDeviceId = deviceId

      do {
        let params = NWParameters.tcp
        params.includePeerToPeer = true
        let listener = try NWListener(using: params)
        var txtRecord = NWTXTRecord()
        txtRecord["deviceId"] = deviceId
        txtRecord["deviceName"] = deviceName
        txtRecord["platform"] = platform
        txtRecord["port"] = "\(port)"
        txtRecord["appVersion"] = appVersion

        let serviceName = "Pulse-\(deviceId.prefix(8))"
        listener.service = NWListener.Service(
          name: serviceName,
          type: Self.serviceType,
          domain: "local.",
          txtRecord: txtRecord
        )
        listener.newConnectionHandler = { connection in
          connection.cancel()
        }

        var completed = false
        listener.stateUpdateHandler = { state in
          switch state {
          case .ready:
            if !completed {
              completed = true
              DispatchQueue.main.async { result(true) }
            }
          case .failed(let error):
            if !completed {
              completed = true
              DispatchQueue.main.async {
                result(FlutterError(code: "ADVERTISE_FAILED", message: error.localizedDescription, details: nil))
              }
            }
          case .cancelled:
            if !completed {
              completed = true
              DispatchQueue.main.async { result(false) }
            }
          default:
            break
          }
        }

        self.listener = listener
        listener.start(queue: self.queue)
      } catch {
        DispatchQueue.main.async {
          result(FlutterError(code: "ADVERTISE_ERROR", message: error.localizedDescription, details: nil))
        }
      }
    }
  }

  private func stopAdvertising(result: @escaping FlutterResult) {
    queue.async { [weak self] in
      self?.listener?.cancel()
      self?.listener = nil
      self?.localDeviceId = nil
      DispatchQueue.main.async { result(true) }
    }
  }

  private func startBrowsing(result: @escaping FlutterResult) {
    queue.async { [weak self] in
      guard let self = self else { return }
      self.cancelBrowserLocked()

      let params = NWParameters.tcp
      params.includePeerToPeer = true
      let browser = NWBrowser(
        for: .bonjourWithTXTRecord(type: Self.serviceType, domain: "local."),
        using: params
      )

      browser.browseResultsChangedHandler = { [weak self] _, changes in
        guard let self = self else { return }
        for change in changes {
          switch change {
          case .added(let browseResult):
            self.resolveAndEmit(browseResult)
          case .changed(old: _, new: let browseResult, flags: _):
            self.resolveAndEmit(browseResult)
          case .removed(let browseResult):
            self.handleRemoved(browseResult)
          case .identical:
            break
          @unknown default:
            break
          }
        }
      }

      var completed = false
      browser.stateUpdateHandler = { state in
        switch state {
        case .ready:
          if !completed {
            completed = true
            DispatchQueue.main.async { result(true) }
          }
        case .failed(let error):
          if !completed {
            completed = true
            DispatchQueue.main.async {
              result(FlutterError(code: "BROWSE_FAILED", message: error.localizedDescription, details: nil))
            }
          }
        case .cancelled:
          if !completed {
            completed = true
            DispatchQueue.main.async { result(false) }
          }
        default:
          break
        }
      }

      self.browser = browser
      browser.start(queue: self.queue)
    }
  }

  private func stopBrowsing(result: @escaping FlutterResult) {
    queue.async { [weak self] in
      self?.cancelBrowserLocked()
      DispatchQueue.main.async { result(true) }
    }
  }

  private func cancelBrowserLocked() {
    browser?.cancel()
    browser = nil
    for (_, conn) in pendingConnections {
      conn.cancel()
    }
    pendingConnections.removeAll()
    endpointDeviceIds.removeAll()
  }

  private func extractTxt(_ metadata: NWBrowser.Result.Metadata) -> [String: String] {
    guard case .bonjour(let txtRecord) = metadata else {
      return [:]
    }
    var dict: [String: String] = [:]
    for key in ["deviceId", "deviceName", "platform", "port", "appVersion"] {
      if let value = txtRecord[key] {
        dict[key] = value
      }
    }
    return dict
  }

  private func endpointKey(_ endpoint: NWEndpoint) -> String {
    return "\(endpoint)"
  }

  private func isLocalService(_ browseResult: NWBrowser.Result, txt: [String: String]) -> Bool {
    guard let localId = localDeviceId, !localId.isEmpty else { return false }
    if let txtId = txt["deviceId"], txtId == localId {
      return true
    }
    if case .service(let name, _, _, _) = browseResult.endpoint,
       name == "Pulse-\(localId.prefix(8))" {
      return true
    }
    return false
  }

  private func resolveAndEmit(_ browseResult: NWBrowser.Result) {
    let txt = extractTxt(browseResult.metadata)
    if isLocalService(browseResult, txt: txt) {
      return
    }
    let epKey = endpointKey(browseResult.endpoint)
    if let deviceId = txt["deviceId"], !deviceId.isEmpty {
      endpointDeviceIds[epKey] = deviceId
    }

    let params = NWParameters.tcp
    params.includePeerToPeer = true
    if let ipOptions = params.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options {
      ipOptions.version = .v4
    }
    let connection = NWConnection(to: browseResult.endpoint, using: params)
    let connId = ObjectIdentifier(connection)
    pendingConnections[connId] = connection

    var resolved = false
    let tryEmitFromPath: (NWConnection) -> Bool = { [weak self] conn in
      guard let self = self,
            !resolved,
            case .hostPort(let host, let endpointPort) = conn.currentPath?.remoteEndpoint,
            let hostString = self.formatHost(host) else {
        return false
      }
      resolved = true
      self.pendingConnections.removeValue(forKey: connId)
      conn.cancel()

      let port = Int(txt["port"] ?? "") ?? Int(endpointPort.rawValue)
      var serviceName = ""
      if case .service(let name, _, _, _) = browseResult.endpoint {
        serviceName = name
      }
      let payload: [String: Any] = [
        "deviceId": txt["deviceId"] ?? serviceName,
        "deviceName": txt["deviceName"] ?? serviceName,
        "platform": txt["platform"] ?? "unknown",
        "host": hostString,
        "port": port,
        "appVersion": txt["appVersion"] ?? "",
      ]
      DispatchQueue.main.async {
        self.channel.invokeMethod("onPeerFound", arguments: payload)
      }
      return true
    }

    connection.stateUpdateHandler = { [weak self, weak connection] state in
      guard let self = self, let connection = connection else { return }
      switch state {
      case .preparing, .waiting, .ready:
        _ = tryEmitFromPath(connection)
      case .failed:
        _ = tryEmitFromPath(connection)
        self.pendingConnections.removeValue(forKey: connId)
      case .cancelled:
        self.pendingConnections.removeValue(forKey: connId)
      default:
        break
      }
    }
    connection.start(queue: queue)

    queue.asyncAfter(deadline: .now() + 5.0) { [weak self, weak connection] in
      guard let self = self, let connection = connection, !resolved else { return }
      resolved = true
      self.pendingConnections.removeValue(forKey: connId)
      connection.cancel()
    }
  }

  private func handleRemoved(_ browseResult: NWBrowser.Result) {
    let txt = extractTxt(browseResult.metadata)
    if isLocalService(browseResult, txt: txt) {
      return
    }
    let epKey = endpointKey(browseResult.endpoint)
    var serviceName = ""
    if case .service(let name, _, _, _) = browseResult.endpoint {
      serviceName = name
    }
    let deviceId = txt["deviceId"] ?? endpointDeviceIds.removeValue(forKey: epKey) ?? serviceName
    if let localId = localDeviceId, deviceId == localId {
      return
    }
    let deviceName = txt["deviceName"] ?? serviceName
    DispatchQueue.main.async {
      self.channel.invokeMethod("onPeerLost", arguments: [
        "deviceId": deviceId,
        "deviceName": deviceName,
      ])
    }
  }

  private func formatHost(_ host: NWEndpoint.Host) -> String? {
    switch host {
    case .ipv4(let addr):
      let bytes = [UInt8](addr.rawValue)
      guard bytes.count == 4 else { return nil }
      return "\(bytes[0]).\(bytes[1]).\(bytes[2]).\(bytes[3])"
    case .ipv6(let addr):
      let raw = "\(addr)"
      let cleaned = raw.split(separator: "%").first.map(String.init) ?? ""
      if cleaned.isEmpty || cleaned.lowercased().hasPrefix("fe80:") {
        return nil
      }
      return cleaned
    case .name(let name, _):
      return name
    @unknown default:
      return nil
    }
  }
}
