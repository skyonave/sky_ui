import 'dart:convert';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:sky_ui_shared/sky_ui_shared.dart';

String secureToken([int bytes = 32]) => base64Url
    .encode(List<int>.generate(bytes, (_) => Random.secure().nextInt(256)))
    .replaceAll('=', '');
String newId(String prefix) => '${prefix}_${secureToken(16)}';
String digest(String value) => sha256.convert(utf8.encode(value)).toString();
String newUuid() {
  final random = Random.secure();
  final b = List<int>.generate(16, (_) => random.nextInt(256));
  b[6] = (b[6] & 15) | 0x40;
  b[8] = (b[8] & 63) | 0x80;
  final s = b.map((v) => v.toRadixString(16).padLeft(2, '0')).join();
  return '${s.substring(0, 8)}-${s.substring(8, 12)}-${s.substring(12, 16)}-${s.substring(16, 20)}-${s.substring(20)}';
}

class StoredConnection {
  const StoredConnection(this.value, this.secrets);
  final Connection value;
  final Map<String, String> secrets;
}

// Explicitly contains client-visible material only, never a server private key.
class ClientEndpoint {
  const ClientEndpoint({
    required this.id,
    required this.name,
    required this.server,
    required this.port,
    required this.protocolId,
    required this.settings,
    required this.credentials,
  });
  final String id;
  final String name;
  final String server;
  final int port;
  final String protocolId;
  final Map<String, String> settings;
  final Map<String, String> credentials;
}

class StoredRecipient {
  const StoredRecipient({
    required this.id,
    required this.name,
    required this.enabled,
    required this.token,
  });
  final String id;
  final String name;
  final bool enabled;
  final String token;
}

class AccessGrant {
  const AccessGrant({
    required this.id,
    required this.recipientId,
    required this.connectionId,
    required this.credentials,
  });
  final String id;
  final String recipientId;
  final String connectionId;
  final Map<String, String> credentials;
}

class PanelData {
  PanelData({
    required this.serverName,
    required this.address,
    List<StoredConnection>? connections,
    List<StoredRecipient>? recipients,
    List<AccessGrant>? grants,
    Map<String, Map<String, String>>? coreSettings,
    this.relays = const [],
    List<NamedRoute>? namedRoutes,
    Map<String, Map<String, String>>? deferredRemoval,
  }) : connections = connections ?? [],
       recipients = recipients ?? [],
       grants = grants ?? [],
       coreSettings = coreSettings ?? {},
       namedRoutes = namedRoutes ?? [],
       deferredRemoval = deferredRemoval ?? {};
  String serverName;
  String address;
  final List<StoredConnection> connections;
  final List<StoredRecipient> recipients;
  final List<AccessGrant> grants;
  final Map<String, Map<String, String>> coreSettings;
  final List<RelayLink> relays;
  final List<NamedRoute> namedRoutes;
  // Last deployed hash per node and engine, retained across offline deletions.
  final Map<String, Map<String, String>> deferredRemoval;

  void removeConnections(Set<String> ids) {
    grants.removeWhere((grant) => ids.contains(grant.connectionId));
    connections.removeWhere((connection) => ids.contains(connection.value.id));
  }

  /// Promote legacy policies without changing effective engine configuration.
  PanelData migrateRoutes() {
    for (var i = 0; i < connections.length; i++) {
      final record = connections[i], c = connections[i].value;
      if (c.routeId.isNotEmpty || c.route.isEmpty && c.routing.isEmpty)
        continue;
      final id = 'route_${c.id}';
      if (!namedRoutes.any((r) => r.id == id)) {
        var name = c.name;
        var suffix = 2;
        while (namedRoutes.any(
          (r) => r.name.toLowerCase() == name.toLowerCase(),
        )) {
          final tail = ' ($suffix)';
          name =
              '${c.name.substring(0, min(c.name.length, 80 - tail.length))}$tail';
          suffix++;
        }
        namedRoutes.add(
          NamedRoute(
            id: id,
            name: name,
            nodes: c.route.isEmpty ? [Connection.localNode] : [...c.route],
            policies: {...c.routing},
          ),
        );
      }
      connections[i] = StoredConnection(
        c.copyWith(routeId: id),
        record.secrets,
      );
    }
    return this;
  }

  PanelData copy() => PanelData(
    serverName: serverName,
    address: address,
    connections: [...connections],
    namedRoutes: [...namedRoutes],
    deferredRemoval: {
      for (final e in deferredRemoval.entries) e.key: {...e.value},
    },
    recipients: [...recipients],
    grants: [...grants],
    coreSettings: {
      for (final e in coreSettings.entries) e.key: {...e.value},
    },
  );

  /// A codec sees only its own instance; grants and recipients keep their identity.
  PanelData forInstance(String instanceId) {
    final owned = connections
        .where(
          (c) =>
              c.value.instanceId == instanceId &&
              c.value.ingress == Connection.localNode,
        )
        .toList();
    final ids = owned.map((c) => c.value.id).toSet();
    return PanelData(
      serverName: serverName,
      address: address,
      connections: owned,
      recipients: [...recipients],
      grants: grants.where((g) => ids.contains(g.connectionId)).toList(),
      coreSettings: {
        if (coreSettings.containsKey(instanceId))
          instanceId: {...coreSettings[instanceId]!},
      },
    );
  }

  Recipient publicRecipient(StoredRecipient value) => Recipient(
    id: value.id,
    name: value.name,
    enabled: value.enabled,
    connectionPorts: {
      for (final grant in grants.where(
        (g) => g.recipientId == value.id && g.credentials['port'] != null,
      ))
        grant.connectionId: int.parse(grant.credentials['port']!),
    },
    connectionIds: grants
        .where((g) => g.recipientId == value.id)
        .map((g) => g.connectionId)
        .toList(),
  );
  bool recipientEnabled(StoredRecipient value) => value.enabled;

  List<AccessGrant> activeGrants(String connectionId) => grants
      .where(
        (g) =>
            g.connectionId == connectionId &&
            recipients.any((u) => u.id == g.recipientId && recipientEnabled(u)),
      )
      .toList();
  List<StoredConnection> get listeningConnections => connections
      .where(
        (c) =>
            c.value.enabled &&
            (!c.value.shareable || activeGrants(c.value.id).isNotEmpty),
      )
      .toList();
}

class RelayLink {
  const RelayLink({
    required this.connectionId,
    required this.index,
    required this.destination,
    required this.source,
    required this.port,
    required this.password,
    required this.inbound,
    this.nextIndex,
    this.targetNode,
    this.routing,
  });

  final String connectionId, destination, source, password;
  final int index, port;
  final bool inbound;
  final int? nextIndex;
  final String? targetNode;
  final NodeRouting? routing;

  String get name => proxyName(connectionId, index);
  static String proxyName(String id, int index) => 'sky-ui/relay/$id/$index';
}
