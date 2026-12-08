import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;

import '../models/sync_peer.dart';
import 'paired_peer_store.dart';
import 'sync_consolidator.dart';
import 'sync_crypto.dart';

/// Pluggable interface for LAN mDNS / Bonjour peer discovery and advertising.
abstract class LanDiscoveryAdapter {
  Future<void> startAdvertising({
    required String deviceId,
    required String deviceName,
    required String platform,
    required int port,
    required String appVersion,
  });

  Future<void> stopAdvertising();

  Future<void> startBrowsing({
    required void Function(SyncPeer peer) onPeerFound,
    required void Function(String deviceId) onPeerLost,
  });

  Future<void> stopBrowsing();

  Future<String?> getDeviceName();
}

/// Native macOS / iOS Bonjour implementation backed by
/// `MethodChannel('com.pulse.training/lan_discovery')`.
class MethodChannelLanDiscoveryAdapter implements LanDiscoveryAdapter {
  static const String channelName = 'com.pulse.training/lan_discovery';

  final MethodChannel _channel;
  void Function(SyncPeer peer)? _onPeerFound;
  void Function(String deviceId)? _onPeerLost;

  MethodChannelLanDiscoveryAdapter({MethodChannel? channel})
      : _channel = channel ?? const MethodChannel(channelName) {
    _channel.setMethodCallHandler(_handleMethodCall);
  }

  Future<dynamic> _handleMethodCall(MethodCall call) async {
    switch (call.method) {
      case 'onPeerFound':
        final args = call.arguments;
        if (args is Map) {
          final peer = SyncPeer.fromJson(Map<String, dynamic>.from(args));
          if (peer.deviceId.isNotEmpty) {
            _onPeerFound?.call(peer);
          }
        }
        return null;
      case 'onPeerLost':
        final args = call.arguments;
        String? deviceId;
        if (args is String) {
          deviceId = args;
        } else if (args is Map) {
          deviceId = args['deviceId'] as String?;
        }
        if (deviceId != null && deviceId.isNotEmpty) {
          _onPeerLost?.call(deviceId);
        }
        return null;
      default:
        return null;
    }
  }

  @override
  Future<void> startAdvertising({
    required String deviceId,
    required String deviceName,
    required String platform,
    required int port,
    required String appVersion,
  }) async {
    try {
      await _channel.invokeMethod<void>('startAdvertising', {
        'deviceId': deviceId,
        'deviceName': deviceName,
        'platform': platform,
        'port': port,
        'appVersion': appVersion,
      });
    } on MissingPluginException {
      // Native channel not registered in headless/test environments.
    }
  }

  @override
  Future<void> stopAdvertising() async {
    try {
      await _channel.invokeMethod<void>('stopAdvertising');
    } on MissingPluginException {
      // Ignore in headless/test environments.
    }
  }

  @override
  Future<void> startBrowsing({
    required void Function(SyncPeer peer) onPeerFound,
    required void Function(String deviceId) onPeerLost,
  }) async {
    _onPeerFound = onPeerFound;
    _onPeerLost = onPeerLost;
    try {
      await _channel.invokeMethod<void>('startBrowsing');
    } on MissingPluginException {
      // Ignore in headless/test environments.
    }
  }

  @override
  Future<void> stopBrowsing() async {
    _onPeerFound = null;
    _onPeerLost = null;
    try {
      await _channel.invokeMethod<void>('stopBrowsing');
    } on MissingPluginException {
      // Ignore in headless/test environments.
    }
  }

  @override
  Future<String?> getDeviceName() async {
    try {
      return await _channel.invokeMethod<String>('getDeviceName');
    } on MissingPluginException {
      return null;
    }
  }
}

/// In-memory discovery adapter for unit and integration tests.
class InMemoryLanDiscoveryAdapter implements LanDiscoveryAdapter {
  final String? deviceNameOverride;
  final Map<String, SyncPeer> _peers = {};
  void Function(SyncPeer peer)? _onPeerFound;
  void Function(String deviceId)? _onPeerLost;

  InMemoryLanDiscoveryAdapter({this.deviceNameOverride});

  @override
  Future<void> startAdvertising({
    required String deviceId,
    required String deviceName,
    required String platform,
    required int port,
    required String appVersion,
  }) async {}

  @override
  Future<void> stopAdvertising() async {}

  @override
  Future<void> startBrowsing({
    required void Function(SyncPeer peer) onPeerFound,
    required void Function(String deviceId) onPeerLost,
  }) async {
    _onPeerFound = onPeerFound;
    _onPeerLost = onPeerLost;
    for (final peer in _peers.values) {
      onPeerFound(peer);
    }
  }

  @override
  Future<void> stopBrowsing() async {
    _onPeerFound = null;
    _onPeerLost = null;
  }

  @override
  Future<String?> getDeviceName() async => deviceNameOverride;

  /// Simulates discovering a peer on the local network.
  void simulatePeerFound(SyncPeer peer) {
    _peers[peer.deviceId] = peer;
    _onPeerFound?.call(peer);
  }

  /// Simulates a peer going offline on the local network.
  void simulatePeerLost(String deviceId) {
    _peers.remove(deviceId);
    _onPeerLost?.call(deviceId);
  }
}

/// Manages local Wi-Fi peer-to-peer discovery, 6-digit authenticated pairing,
/// and encrypted bidirectional [SyncBundle] synchronization.
class LanSyncService extends ChangeNotifier {
  final PairedPeerStore _peerStore;
  final LanDiscoveryAdapter _discoveryAdapter;
  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final InternetAddress? _bindAddress;
  final Duration _debounceDuration;
  final String appVersion;

  Future<SyncBundle> Function()? buildLocalBundle;
  Future<ConsolidationResult> Function(SyncBundle remoteBundle)?
      onMergeRemoteBundle;
  void Function(PendingPairingRequest request)? onIncomingPairingRequest;

  HttpServer? _server;
  Timer? _debounceTimer;
  bool _isRunning = false;
  bool _isSyncing = false;
  String _deviceId = '';
  String _deviceName = '';
  String _platform = Platform.isIOS ? 'iOS' : 'macOS';
  int _listeningPort = 0;
  String? _lastError;
  DateTime? _lastSyncAt;

  final Map<String, PairedPeerRecord> _pairedRecords = {};
  final Map<String, SyncPeer> _discoveredPeers = {};
  PendingPairingRequest? _pendingPairingRequest;

  // Tracks recently confirmed or declined incoming pairing requests so
  // out-of-order confirm HTTP calls from the initiator behave deterministically.
  final Map<String, PendingPairingRequest> _confirmedIncomingRequests = {};
  final Map<String, Completer<bool>> _incomingPairingDecisions = {};
  final Map<String, DateTime> _declinedPeerIds = {};
  final Map<String, DateTime> _seenSyncNonces = {};
  bool _isDisposed = false;

  /// Builds an IPv4/IPv6-safe HTTP [Uri] for a peer host and port.
  static Uri buildPeerUri(String host, int port, String path) {
    var sanitized = host.trim();
    final zoneIdx = sanitized.indexOf('%');
    if (zoneIdx != -1) {
      sanitized = sanitized.substring(0, zoneIdx);
    }
    final authority = sanitized.contains(':') && !sanitized.startsWith('[')
        ? '[$sanitized]:$port'
        : '$sanitized:$port';
    return Uri.http(authority, path);
  }

  void _safeNotifyListeners() {
    if (!_isDisposed) {
      notifyListeners();
    }
  }

  LanSyncService({
    PairedPeerStore? peerStore,
    LanDiscoveryAdapter? discoveryAdapter,
    http.Client? httpClient,
    InternetAddress? bindAddress,
    Duration debounceDuration = const Duration(seconds: 2),
    this.appVersion = '1.5.2',
    this.buildLocalBundle,
    this.onMergeRemoteBundle,
    this.onIncomingPairingRequest,
  })  : _peerStore = peerStore ?? const PairedPeerStore(),
        _discoveryAdapter =
            discoveryAdapter ?? MethodChannelLanDiscoveryAdapter(),
        _httpClient = httpClient ?? http.Client(),
        _ownsHttpClient = httpClient == null,
        _bindAddress = bindAddress,
        _debounceDuration = debounceDuration;

  String get deviceId => _deviceId;
  String get deviceName => _deviceName;
  String get platform => _platform;
  int get listeningPort => _listeningPort;
  bool get isRunning => _isRunning;
  bool get isSyncing => _isSyncing;
  PendingPairingRequest? get pendingPairingRequest => _pendingPairingRequest;
  String? get lastError => _lastError;
  DateTime? get lastSyncAt => _lastSyncAt;

  /// Combined list of online discovered peers and offline paired peers.
  List<SyncPeer> get peers {
    final merged = <String, SyncPeer>{};

    for (final record in _pairedRecords.values) {
      merged[record.deviceId] = SyncPeer(
        deviceId: record.deviceId,
        deviceName: record.deviceName,
        platform: record.platform,
        host: '',
        port: 0,
        isPaired: true,
        isOnline: false,
        lastSyncedAt: record.lastSyncedAt,
      );
    }

    for (final discovered in _discoveredPeers.values) {
      final record = _pairedRecords[discovered.deviceId];
      merged[discovered.deviceId] = discovered.copyWith(
        isPaired: record != null,
        isOnline: true,
        lastSyncedAt: record?.lastSyncedAt ?? discovered.lastSyncedAt,
      );
    }

    final list = merged.values.toList()
      ..sort((a, b) {
        if (a.isOnline != b.isOnline) return a.isOnline ? -1 : 1;
        if (a.isPaired != b.isPaired) return a.isPaired ? -1 : 1;
        return a.deviceName.compareTo(b.deviceName);
      });
    return List.unmodifiable(list);
  }

  List<SyncPeer> get onlinePeers =>
      List.unmodifiable(peers.where((p) => p.isOnline));

  List<SyncPeer> get pairedPeers =>
      List.unmodifiable(peers.where((p) => p.isPaired));

  /// Starts the embedded HTTP server, loads persisted peer identity/records,
  /// and begins Bonjour advertising and browsing.
  Future<void> start() async {
    if (_isRunning) return;
    _lastError = null;

    final nativeName = await _discoveryAdapter.getDeviceName();
    final storeData = await _peerStore.loadOrCreate(
      defaultDeviceName: nativeName,
    );

    _deviceId = storeData.deviceId;
    _deviceName = (nativeName != null && nativeName.trim().isNotEmpty)
        ? nativeName.trim()
        : storeData.deviceName;
    _platform = Platform.isIOS ? 'iOS' : 'macOS';

    _pairedRecords
      ..clear()
      ..addEntries(storeData.peers.map((p) => MapEntry(p.deviceId, p)));

    final server = await HttpServer.bind(
      _bindAddress ?? InternetAddress.anyIPv4,
      0,
    );
    _server = server;
    _listeningPort = server.port;
    _isRunning = true;

    server.listen(
      _handleHttpRequest,
      onError: (Object err) {
        _lastError = err.toString();
        notifyListeners();
      },
    );

    await _discoveryAdapter.startAdvertising(
      deviceId: _deviceId,
      deviceName: _deviceName,
      platform: _platform,
      port: _listeningPort,
      appVersion: appVersion,
    );

    await _discoveryAdapter.startBrowsing(
      onPeerFound: _handlePeerFound,
      onPeerLost: _handlePeerLost,
    );

    notifyListeners();
  }

  /// Stops discovery, advertising, and the embedded HTTP server.
  Future<void> stop() async {
    _debounceTimer?.cancel();
    _debounceTimer = null;

    if (!_isRunning && _server == null) return;

    await _discoveryAdapter.stopBrowsing();
    await _discoveryAdapter.stopAdvertising();

    final server = _server;
    _server = null;
    _listeningPort = 0;
    _isRunning = false;

    if (server != null) {
      await server.close(force: true);
    }

    notifyListeners();
  }

  /// Initiates a 6-digit pairing handshake with [peer].
  Future<PendingPairingRequest> requestPairing(SyncPeer peer) async {
    if (!_isRunning) {
      throw StateError('LanSyncService must be started before pairing.');
    }
    if (peer.host.isEmpty || peer.port <= 0) {
      throw ArgumentError('Peer ${peer.deviceId} is not reachable.');
    }

    final localNonce = SyncCrypto.generateNonce();
    final uri = buildPeerUri(peer.host, peer.port, '/pulse/pair/request');
    final response = await _httpClient
        .post(
          uri,
          headers: const {'content-type': 'application/json'},
          body: jsonEncode({
            'deviceId': _deviceId,
            'deviceName': _deviceName,
            'platform': _platform,
            'port': _listeningPort,
            'nonce': localNonce,
          }),
        )
        .timeout(const Duration(seconds: 10));

    if (response.statusCode != HttpStatus.ok) {
      throw HttpException(
        'Pairing request rejected (${response.statusCode}): ${response.body}',
        uri: uri,
      );
    }

    final decoded = jsonDecode(response.body) as Map<String, dynamic>;
    final remoteId = (decoded['deviceId'] as String?) ?? peer.deviceId;
    final remoteName = (decoded['deviceName'] as String?) ?? peer.deviceName;
    final remotePlatform = (decoded['platform'] as String?) ?? peer.platform;
    final remoteNonce = (decoded['nonce'] as String?) ?? '';
    if (remoteNonce.isEmpty) {
      throw const FormatException('Responder returned an empty nonce.');
    }

    final code = SyncCrypto.deriveVerificationCode(
      idA: _deviceId,
      nonceA: localNonce,
      idB: remoteId,
      nonceB: remoteNonce,
    );

    final request = PendingPairingRequest(
      peerId: remoteId,
      peerName: remoteName,
      peerPlatform: remotePlatform,
      peerHost: peer.host,
      peerPort: peer.port,
      verificationCode: code,
      localNonce: localNonce,
      remoteNonce: remoteNonce,
      isIncoming: false,
      expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 2)),
    );

    _pendingPairingRequest = request;
    notifyListeners();
    return request;
  }

  /// Confirms the active [pendingPairingRequest], derives the shared secret,
  /// and persists the [PairedPeerRecord].
  Future<bool> confirmPendingPairing() async {
    final pending = _pendingPairingRequest;
    if (pending == null || pending.isExpired) {
      _pendingPairingRequest = null;
      notifyListeners();
      return false;
    }

    if (!pending.isIncoming) {
      final uri = buildPeerUri(
        pending.peerHost,
        pending.peerPort,
        '/pulse/pair/confirm',
      );
      final remaining = pending.expiresAt.difference(DateTime.now().toUtc());
      final waitSeconds = remaining.inSeconds.clamp(5, 120);
      final http.Response response;
      try {
        response = await _httpClient
            .post(
              uri,
              headers: const {'content-type': 'application/json'},
              body: jsonEncode({
                'deviceId': _deviceId,
                'deviceName': _deviceName,
                'platform': _platform,
                'verificationCode': pending.verificationCode,
                'accepted': true,
              }),
            )
            .timeout(Duration(seconds: waitSeconds));
      } catch (e) {
        _pendingPairingRequest = null;
        _lastError = 'Pairing failed: $e';
        _safeNotifyListeners();
        return false;
      }

      if (response.statusCode != HttpStatus.ok) {
        _pendingPairingRequest = null;
        _lastError = 'Peer declined pairing (${response.statusCode}).';
        _safeNotifyListeners();
        return false;
      }

      final body = jsonDecode(response.body) as Map<String, dynamic>;
      if (body['paired'] != true) {
        _pendingPairingRequest = null;
        _safeNotifyListeners();
        return false;
      }
    }

    final secret = SyncCrypto.derivePairingSecret(
      idA: _deviceId,
      nonceA: pending.localNonce,
      idB: pending.peerId,
      nonceB: pending.remoteNonce,
    );

    final record = PairedPeerRecord(
      deviceId: pending.peerId,
      deviceName: pending.peerName,
      platform: pending.peerPlatform,
      sharedSecretBase64: secret,
      pairedAt: DateTime.now().toUtc(),
    );

    await _peerStore.upsertPeer(record);
    _pairedRecords[record.deviceId] = record;
    _pendingPairingRequest = null;
    _lastError = null;
    if (pending.isIncoming) {
      _confirmedIncomingRequests[pending.peerId] = pending;
      final decision = _incomingPairingDecisions.remove(pending.peerId);
      if (decision != null && !decision.isCompleted) {
        decision.complete(true);
      }
    }
    _safeNotifyListeners();
    return true;
  }

  /// Declines and clears the active [pendingPairingRequest].
  Future<void> declinePendingPairing() async {
    final pending = _pendingPairingRequest;
    if (pending == null) return;

    _pendingPairingRequest = null;
    if (pending.isIncoming) {
      _confirmedIncomingRequests.remove(pending.peerId);
      _declinedPeerIds[pending.peerId] =
          DateTime.now().toUtc().add(const Duration(minutes: 2));
      final decision = _incomingPairingDecisions.remove(pending.peerId);
      if (decision != null && !decision.isCompleted) {
        decision.complete(false);
      }
    } else if (pending.peerHost.isNotEmpty && pending.peerPort > 0) {
      try {
        final uri = buildPeerUri(
          pending.peerHost,
          pending.peerPort,
          '/pulse/pair/confirm',
        );
        await _httpClient
            .post(
              uri,
              headers: const {'content-type': 'application/json'},
              body: jsonEncode({
                'deviceId': _deviceId,
                'accepted': false,
              }),
            )
            .timeout(const Duration(seconds: 5));
      } catch (_) {}
    }

    notifyListeners();
  }

  /// Performs an encrypted bidirectional sync with a paired, online [peer].
  Future<ConsolidationResult?> syncWithPeer(SyncPeer peer) async {
    final record = _pairedRecords[peer.deviceId];
    if (record == null) {
      _lastError = 'Peer ${peer.deviceName} is not paired.';
      notifyListeners();
      return null;
    }
    if (peer.host.isEmpty || peer.port <= 0) {
      _lastError = 'Peer ${peer.deviceName} is offline.';
      notifyListeners();
      return null;
    }

    _isSyncing = true;
    _lastError = null;
    notifyListeners();

    try {
      final localBundle = await _buildLocalBundleOrDefault();
      final encryptedRequest = await SyncCrypto.encryptPayloadAsync(
        jsonEncode(localBundle.toJson()),
        record.sharedSecretBase64,
      );

      final uri = buildPeerUri(peer.host, peer.port, '/pulse/sync');
      final response = await _httpClient
          .post(
            uri,
            headers: const {'content-type': 'application/json'},
            body: jsonEncode({
              'senderDeviceId': _deviceId,
              'envelope': encryptedRequest,
            }),
          )
          .timeout(const Duration(seconds: 60));

      if (response.statusCode != HttpStatus.ok) {
        throw HttpException(
          'Sync failed (${response.statusCode}): ${response.body}',
          uri: uri,
        );
      }

      final decoded = jsonDecode(response.body) as Map<String, dynamic>;
      final encryptedResponse = decoded['envelope'] as String?;
      if (encryptedResponse == null || encryptedResponse.isEmpty) {
        throw const FormatException('Missing encrypted sync response envelope.');
      }

      final decryptedJson = await SyncCrypto.decryptPayloadAsync(
        encryptedResponse,
        record.sharedSecretBase64,
      );
      final remoteBundle = SyncBundle.fromJson(
        jsonDecode(decryptedJson) as Map<String, dynamic>,
      );

      final result = await _mergeRemoteBundle(remoteBundle);
      final now = DateTime.now().toUtc();
      _lastSyncAt = now;

      final updatedRecord = record.copyWith(lastSyncedAt: now);
      await _peerStore.upsertPeer(updatedRecord);
      _pairedRecords[record.deviceId] = updatedRecord;

      return result;
    } catch (e) {
      _lastError = e.toString();
      rethrow;
    } finally {
      _isSyncing = false;
      notifyListeners();
    }
  }

  /// Syncs sequentially with all currently online paired peers.
  Future<List<ConsolidationResult>> syncWithAllOnlinePeers() async {
    final results = <ConsolidationResult>[];
    for (final peer in onlinePeers.where((p) => p.isPaired)) {
      try {
        final result = await syncWithPeer(peer);
        if (result != null) {
          results.add(result);
        }
      } catch (e) {
        _lastError = e.toString();
      }
    }
    return results;
  }

  /// Removes a paired peer's shared secret and marks it unpaired.
  Future<void> unpairPeer(String deviceId) async {
    _pairedRecords.remove(deviceId);
    _confirmedIncomingRequests.remove(deviceId);
    await _peerStore.removePeer(deviceId);
    notifyListeners();
  }

  /// Schedules a debounced sync across all online paired peers.
  void scheduleDebouncedSync() {
    if (!_isRunning) return;
    _debounceTimer?.cancel();
    _debounceTimer = Timer(_debounceDuration, () {
      syncWithAllOnlinePeers();
    });
  }

  @override
  void dispose() {
    _isDisposed = true;
    _debounceTimer?.cancel();
    _debounceTimer = null;
    for (final completer in _incomingPairingDecisions.values) {
      if (!completer.isCompleted) {
        completer.complete(false);
      }
    }
    _incomingPairingDecisions.clear();
    if (_isRunning) {
      _isRunning = false;
      unawaited(_discoveryAdapter.stopBrowsing());
      unawaited(_discoveryAdapter.stopAdvertising());
    }
    _server?.close(force: true);
    _server = null;
    if (_ownsHttpClient) {
      _httpClient.close();
    }
    super.dispose();
  }

  // ---------------------------------------------------------------------------
  // Discovery Callbacks
  // ---------------------------------------------------------------------------

  void _handlePeerFound(SyncPeer peer) {
    if (peer.deviceId.isEmpty || peer.deviceId == _deviceId) return;
    _discoveredPeers[peer.deviceId] = peer.copyWith(
      isOnline: true,
      lastSeenAt: DateTime.now().toUtc(),
    );
    notifyListeners();
  }

  void _handlePeerLost(String deviceId) {
    if (_discoveredPeers.remove(deviceId) != null) {
      notifyListeners();
    }
  }

  // ---------------------------------------------------------------------------
  // Embedded HTTP Server Routing
  // ---------------------------------------------------------------------------

  Future<void> _handleHttpRequest(HttpRequest request) async {
    try {
      final path = request.uri.path;
      final method = request.method.toUpperCase();

      if (method == 'GET' && path == '/pulse/info') {
        await _writeJson(request.response, HttpStatus.ok, {
          'deviceId': _deviceId,
          'deviceName': _deviceName,
          'platform': _platform,
          'appVersion': appVersion,
          'port': _listeningPort,
        });
        return;
      }

      if (method == 'POST' && path == '/pulse/pair/request') {
        await _handlePairRequest(request);
        return;
      }

      if (method == 'POST' && path == '/pulse/pair/confirm') {
        await _handlePairConfirm(request);
        return;
      }

      if (method == 'POST' && path == '/pulse/sync') {
        await _handleSyncRequest(request);
        return;
      }

      await _writeJson(request.response, HttpStatus.notFound, {
        'error': 'Not found',
      });
    } catch (e) {
      try {
        await _writeJson(request.response, HttpStatus.internalServerError, {
          'error': e.toString(),
        });
      } catch (_) {}
    }
  }

  Future<void> _handlePairRequest(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final peerId = (body['deviceId'] as String?) ?? '';
    final peerName = (body['deviceName'] as String?) ?? 'Pulse Device';
    final peerPlatform = (body['platform'] as String?) ?? 'macOS';
    final peerPort = (body['port'] as num?)?.toInt() ?? 0;
    final remoteNonce = (body['nonce'] as String?) ?? '';

    if (peerId.isEmpty || remoteNonce.isEmpty) {
      await _writeJson(request.response, HttpStatus.badRequest, {
        'error': 'Missing deviceId or nonce',
      });
      return;
    }

    _declinedPeerIds.remove(peerId);
    _confirmedIncomingRequests.remove(peerId);
    final prevDecision = _incomingPairingDecisions.remove(peerId);
    if (prevDecision != null && !prevDecision.isCompleted) {
      prevDecision.complete(false);
    }
    _incomingPairingDecisions[peerId] = Completer<bool>();

    final localNonce = SyncCrypto.generateNonce();
    final code = SyncCrypto.deriveVerificationCode(
      idA: _deviceId,
      nonceA: localNonce,
      idB: peerId,
      nonceB: remoteNonce,
    );

    final peerHost = request.connectionInfo?.remoteAddress.address ?? '';
    final pending = PendingPairingRequest(
      peerId: peerId,
      peerName: peerName,
      peerPlatform: peerPlatform,
      peerHost: peerHost,
      peerPort: peerPort,
      verificationCode: code,
      localNonce: localNonce,
      remoteNonce: remoteNonce,
      isIncoming: true,
      expiresAt: DateTime.now().toUtc().add(const Duration(minutes: 2)),
    );

    _pendingPairingRequest = pending;
    onIncomingPairingRequest?.call(pending);
    notifyListeners();

    await _writeJson(request.response, HttpStatus.ok, {
      'deviceId': _deviceId,
      'deviceName': _deviceName,
      'platform': _platform,
      'nonce': localNonce,
    });
  }

  Future<void> _handlePairConfirm(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final peerId = (body['deviceId'] as String?) ?? '';
    final accepted = (body['accepted'] as bool?) ?? true;
    final code = (body['verificationCode'] as String?) ?? '';

    if (peerId.isEmpty) {
      await _writeJson(request.response, HttpStatus.badRequest, {
        'error': 'Missing deviceId',
      });
      return;
    }

    if (!accepted) {
      if (_pendingPairingRequest?.peerId == peerId) {
        _pendingPairingRequest = null;
        _safeNotifyListeners();
      }
      _confirmedIncomingRequests.remove(peerId);
      final decision = _incomingPairingDecisions.remove(peerId);
      if (decision != null && !decision.isCompleted) {
        decision.complete(false);
      }
      await _writeJson(request.response, HttpStatus.ok, {'paired': false});
      return;
    }

    final declinedUntil = _declinedPeerIds[peerId];
    if (declinedUntil != null && DateTime.now().toUtc().isBefore(declinedUntil)) {
      await _writeJson(request.response, HttpStatus.forbidden, {
        'paired': false,
        'declined': true,
      });
      return;
    }

    final confirmed = _confirmedIncomingRequests[peerId];
    if (confirmed != null) {
      if (confirmed.isExpired) {
        _confirmedIncomingRequests.remove(peerId);
        await _writeJson(request.response, HttpStatus.gone, {
          'paired': false,
          'error': 'Pairing request expired for $peerId',
        });
        return;
      }
      if (code != confirmed.verificationCode) {
        await _writeJson(request.response, HttpStatus.forbidden, {
          'paired': false,
          'error': 'Verification code mismatch',
        });
        return;
      }
      await _writeJson(request.response, HttpStatus.ok, {'paired': true});
      return;
    }

    final pending =
        _pendingPairingRequest?.peerId == peerId ? _pendingPairingRequest : null;
    if (pending == null || pending.isExpired) {
      await _writeJson(request.response, HttpStatus.gone, {
        'paired': false,
        'error': 'No active pairing request for $peerId',
      });
      return;
    }

    if (code != pending.verificationCode) {
      await _writeJson(request.response, HttpStatus.forbidden, {
        'paired': false,
        'error': 'Verification code mismatch',
      });
      return;
    }

    // Responder has not confirmed yet; wait until local user confirms or declines.
    final decision = _incomingPairingDecisions[peerId];
    if (decision == null) {
      await _writeJson(request.response, HttpStatus.gone, {
        'paired': false,
        'error': 'No active pairing decision for $peerId',
      });
      return;
    }

    final remaining = pending.expiresAt.difference(DateTime.now().toUtc());
    if (remaining.isNegative) {
      await _writeJson(request.response, HttpStatus.gone, {
        'paired': false,
        'error': 'Pairing request expired for $peerId',
      });
      return;
    }

    final userConfirmed = await decision.future.timeout(
      remaining,
      onTimeout: () => false,
    );
    if (!userConfirmed) {
      await _writeJson(request.response, HttpStatus.forbidden, {
        'paired': false,
        'declined': true,
      });
      return;
    }

    await _writeJson(request.response, HttpStatus.ok, {
      'paired': true,
    });
  }

  Future<void> _handleSyncRequest(HttpRequest request) async {
    final body = await _readJsonBody(request);
    final senderId = (body['senderDeviceId'] as String?) ?? '';
    final envelope = body['envelope'] as String?;

    final record = _pairedRecords[senderId];
    if (record == null) {
      await _writeJson(request.response, HttpStatus.unauthorized, {
        'error': 'Unknown or unpaired deviceId',
      });
      return;
    }

    if (envelope == null || envelope.isEmpty) {
      await _writeJson(request.response, HttpStatus.badRequest, {
        'error': 'Missing encrypted envelope',
      });
      return;
    }

    final String plaintext;
    try {
      plaintext = await SyncCrypto.decryptPayloadAsync(
        envelope,
        record.sharedSecretBase64,
      );
    } on SyncCryptoException catch (e) {
      await _writeJson(request.response, HttpStatus.unauthorized, {
        'error': e.message,
      });
      return;
    }

    // Reject replayed envelopes within the clock-skew window.
    final nowUtc = DateTime.now().toUtc();
    _seenSyncNonces.removeWhere((_, expiresAt) => nowUtc.isAfter(expiresAt));
    final envelopeMap = jsonDecode(envelope) as Map<String, dynamic>;
    final envelopeNonce = (envelopeMap['nonce'] as String?) ?? '';
    if (envelopeNonce.isNotEmpty) {
      final replayKey = '$senderId:$envelopeNonce';
      if (_seenSyncNonces.containsKey(replayKey)) {
        await _writeJson(request.response, HttpStatus.unauthorized, {
          'error': 'Replayed sync envelope rejected',
        });
        return;
      }
      _seenSyncNonces[replayKey] = nowUtc.add(const Duration(minutes: 6));
    }

    final remoteBundle = SyncBundle.fromJson(
      jsonDecode(plaintext) as Map<String, dynamic>,
    );
    final consolidation = await _mergeRemoteBundle(remoteBundle);

    final now = DateTime.now().toUtc();
    _lastSyncAt = now;
    final updatedRecord = record.copyWith(lastSyncedAt: now);
    await _peerStore.upsertPeer(updatedRecord);
    _pairedRecords[record.deviceId] = updatedRecord;
    notifyListeners();

    final encryptedResponse = await SyncCrypto.encryptPayloadAsync(
      jsonEncode(consolidation.mergedBundle.toJson()),
      record.sharedSecretBase64,
    );

    await _writeJson(request.response, HttpStatus.ok, {
      'senderDeviceId': _deviceId,
      'envelope': encryptedResponse,
    });
  }

  // ---------------------------------------------------------------------------
  // Bundle & HTTP Helpers
  // ---------------------------------------------------------------------------

  Future<SyncBundle> _buildLocalBundleOrDefault() async {
    final builder = buildLocalBundle;
    if (builder != null) {
      return builder();
    }
    return SyncBundle(
      deviceId: _deviceId,
      deviceName: _deviceName,
      platform: _platform,
      generatedAt: DateTime.now().toUtc(),
    );
  }

  Future<ConsolidationResult> _mergeRemoteBundle(
    SyncBundle remoteBundle,
  ) async {
    final callback = onMergeRemoteBundle;
    if (callback != null) {
      return callback(remoteBundle);
    }
    final localBundle = await _buildLocalBundleOrDefault();
    return SyncConsolidator.consolidate(
      local: localBundle,
      remote: remoteBundle,
    );
  }

  Future<Map<String, dynamic>> _readJsonBody(HttpRequest request) async {
    final raw = await utf8.decoder.bind(request).join();
    if (raw.trim().isEmpty) return const {};
    final decoded = jsonDecode(raw);
    if (decoded is Map) {
      return Map<String, dynamic>.from(decoded);
    }
    throw const FormatException('Expected JSON object body');
  }

  Future<void> _writeJson(
    HttpResponse response,
    int statusCode,
    Map<String, dynamic> body,
  ) async {
    response.statusCode = statusCode;
    response.headers.contentType = ContentType.json;
    response.write(jsonEncode(body));
    await response.close();
  }
}
