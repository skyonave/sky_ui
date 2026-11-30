import 'package:sky_ui_shared/sky_ui_shared.dart';

import '../../shared/api_exception.dart';
import '../configuration/relay_routes.dart';
import '../configuration/route_policy.dart';
import '../contracts/access_environment.dart';
import '../engines/core_manager.dart';
import '../engines/registry.dart';
import 'records.dart';
import 'port_reservations.dart';
import 'validation.dart';

/// Mutates a draft only; ConfigurationTransaction owns all persistence/activation.
class ConnectionCommands {
  ConnectionCommands({
    required this.config,
    required this.registry,
    required this.portProbe,
    this.routes,
  });
  final AccessEnvironment config;
  final EngineRegistry registry;
  final Future<bool> Function(int) portProbe;
  final RelayRoutes? routes;
  Map<String, CoreManager> get managers => registry.managers;

  Future<void> saveRouting(
    PanelData data,
    String id,
    String node,
    NodeRouting policy,
  ) async {
    final index = data.connections.indexWhere((c) => c.value.id == id);
    if (index < 0) throw const ApiException('not_found', status: 404);
    final old = data.connections[index];
    if (old.value.routeId.isNotEmpty) {
      throw const ApiException('route_shared_edit_required', status: 409);
    }
    final input = old.value.copyWith(
      routing: {...old.value.routing, node: policy},
    );
    _checkRouting(input, input.settings);
    final value = input.copyWith(
      routing: RoutePolicy.validate(input, previous: old.value.routing),
    );
    final secrets = {...old.secrets};
    if (value.route.isNotEmpty) {
      if (routes == null)
        throw const ApiException('route_node_missing', status: 409);
      secrets.removeWhere((key, _) => key.startsWith('relay:'));
      secrets.addAll(await routes!.prepare(data, value, old));
    }
    data.connections[index] = StoredConnection(value, secrets);
  }

  void _checkRouting(Connection input, Map<String, String> settings) {
    if (input.coreId == 'mihomo' &&
        input.routing[input.ingress]?.isDefault == false &&
        ((settings['routingRule'] ?? '').isNotEmpty ||
            !{'', 'DIRECT'}.contains(settings['routingProxy'] ?? ''))) {
      throw const ApiException('route_policy_conflict', status: 422);
    }
  }

  Future<void> save(PanelData data, Connection input, {String? id}) async {
    if (input.routeId.isNotEmpty) {
      final selected = data.namedRoutes
          .where((r) => r.id == input.routeId)
          .firstOrNull;
      if (selected == null)
        throw const ApiException('route_not_found', status: 422);
      input = input.copyWith(
        route:
            selected.nodes.length == 1 &&
                selected.nodes.single == Connection.localNode
            ? const []
            : selected.nodes,
        routing: selected.policies,
      );
    }
    final old = data.connections.where((c) => c.value.id == id).firstOrNull;
    registry.owner(input);
    final codec = registry.codec(input.coreId);
    if (id != null && old == null)
      throw const ApiException('not_found', status: 404);
    if (old == null && productProtocol(input.protocolId) == null)
      throw const ApiException('protocol_unavailable', status: 422);
    if (old != null &&
        (old.value.coreId != input.coreId ||
            old.value.protocolId != input.protocolId ||
            old.value.instanceId != input.instanceId)) {
      throw const ApiException('connection_identity_immutable', status: 422);
    }
    final name = validatedName(input.name);
    final definition = codec.protocols
        .where((p) => p.id == input.protocolId && p.available)
        .firstOrNull;
    if (definition == null)
      throw const ApiException('protocol_unavailable', status: 422);
    final port = definition.usesPort ? input.port : null;
    if (input.route.isNotEmpty &&
        (routes == null || port == null || port < 1024)) {
      throw const ApiException('route_invalid', status: 422);
    }
    if (definition.usesPort && (port == null || port < 1 || port > 65535))
      throw const ApiException('port_invalid', status: 422);
    if (port != null) {
      final local = input.ingress == Connection.localNode;
      final remote = local ? null : routes?.transport.nodes()[input.ingress];
      if (!local && remote == null)
        throw const ApiException('route_node_missing', status: 409);
      final reserved = local
          ? localServicePorts(
              config.port,
              managers.values.map((m) => m.core.controller.port),
            )
          : {remote!.port};
      if (reserved.contains(port))
        throw const ApiException('port_reserved', status: 422);
      if (allocatedPortsOnNode(
        data,
        input.ingress,
        exceptConnection: id,
        exceptOwnGrants: true,
      ).contains(port))
        throw const ApiException('port_in_use', status: 422);
    }
    if (definition.isolatedBindings &&
        old != null &&
        old.value.port != port &&
        data.grants.any(
          (g) => g.connectionId == id && g.credentials['port'] == '$port',
        ))
      throw const ApiException('port_in_use', status: 422);
    if (port != null &&
        (old == null ||
            old.value.port != port ||
            old.value.ingress != input.ingress)) {
      final transport = routes?.transport;
      final occupied = input.ingress == Connection.localNode
          ? !await portProbe(port)
          : transport is EngineRelayTransport &&
                (await transport.occupiedPorts(input.ingress)).contains(port);
      if (occupied) throw const ApiException('port_in_use', status: 422);
    }
    final secretInput = {...input.settings};
    for (final f
        in definition
            .activeFields(definition.defaults(input.settings))
            .where((f) => f.secret)) {
      if ((secretInput[f.id] ?? '').isEmpty &&
          old?.secrets['field:${f.id}'] != null)
        secretInput[f.id] = old!.secrets['field:${f.id}']!;
    }
    final settings = codec.validateSettings(
      Connection(
        id: input.id,
        name: input.name,
        coreId: input.coreId,
        protocolId: input.protocolId,
        instanceId: input.instanceId,
        port: input.port,
        enabled: input.enabled,
        settings: secretInput,
      ),
    );
    if (input.route.isNotEmpty &&
        (input.route.length > 1 &&
                !NodeRouting.supportsProxyCascade(input.coreId) ||
            !definition.shareable ||
            input.ingress != Connection.localNode &&
                settings['security'] == 'TLS' &&
                settings['certificateSource'] != 'custom' ||
            (settings['routingRule'] ?? '').isNotEmpty ||
            !{'', 'DIRECT'}.contains(settings['routingProxy'] ?? ''))) {
      throw const ApiException('route_protocol_unsupported', status: 422);
    }
    if (input.routing.isNotEmpty) _checkRouting(input, settings);
    final routing = RoutePolicy.validate(
      input,
      previous: input.routeId.isNotEmpty
          ? input.routing
          : old?.value.routing ?? const {},
    );
    final secretIds = definition.fields
        .where((f) => f.secret)
        .map((f) => f.id)
        .toSet();
    final value = Connection(
      id: id ?? newId('c'),
      name: name,
      coreId: input.coreId,
      instanceId: input.instanceId,
      protocolId: input.protocolId,
      port: port,
      enabled: input.enabled,
      settings: settings,
      shareable: definition.shareable,
      route: input.route,
      routeId: input.routeId,
      routing: routing,
    );
    final secrets = await codec.connectionSecrets(
      value,
      previous: old?.secrets ?? const {},
    );
    secrets.removeWhere((key, _) => key.startsWith('relay:'));
    if (value.route.isNotEmpty) {
      secrets.addAll(await routes!.prepare(data, value, old));
    }
    for (final key in secretIds) {
      if ((settings[key] ?? '').isNotEmpty)
        secrets['field:$key'] = settings[key]!;
    }
    final safeValue = Connection(
      id: value.id,
      name: value.name,
      coreId: value.coreId,
      instanceId: value.instanceId,
      protocolId: value.protocolId,
      port: value.port,
      enabled: value.enabled,
      shareable: value.shareable,
      settings: Map.from(settings)
        ..removeWhere((key, _) => secretIds.contains(key)),
      configuredSecrets: secretIds
          .where((key) => secrets.containsKey('field:$key'))
          .toList(),
      route: value.route,
      routeId: value.routeId,
      routing: value.routing,
    );
    final record = StoredConnection(safeValue, secrets);
    for (var i = 0; i < data.grants.length; i++) {
      final grant = data.grants[i];
      if (grant.connectionId != value.id) continue;
      data.grants[i] = AccessGrant(
        id: grant.id,
        recipientId: grant.recipientId,
        connectionId: grant.connectionId,
        credentials: await codec.grantCredentials(
          record,
          previous: grant.credentials,
        ),
      );
    }
    if (definition.isolatedBindings &&
        old != null &&
        old.value.port != value.port) {
      for (var i = 0; i < data.grants.length; i++) {
        final grant = data.grants[i];
        if (grant.connectionId == value.id &&
            grant.credentials['port'] == '${old.value.port}')
          data.grants[i] = AccessGrant(
            id: grant.id,
            recipientId: grant.recipientId,
            connectionId: grant.connectionId,
            credentials: {...grant.credentials, 'port': '${value.port}'},
          );
      }
    }
    if (old == null) {
      data.connections.add(record);
    } else {
      data.connections[data.connections.indexOf(old)] = record;
    }
  }
}
