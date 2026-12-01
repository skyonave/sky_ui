import 'dart:convert';

import 'package:sky_ui_shared/sky_ui_shared.dart';

import '../access/records.dart';

/// One standalone client configuration per granted NaiveProxy connection.
ShareLink singBoxNaiveFile(ClientEndpoint endpoint) {
  final settings = endpoint.settings;
  final quic = settings['transport'] == 'HTTP/3';
  final certificate = settings['tlsCertificate'];
  final profile = {
    'dns': {
      'servers': [
        {'type': 'local', 'tag': 'bootstrap'},
        {
          'type': 'https',
          'tag': 'remote',
          'server': '1.1.1.1',
          'detour': 'proxy',
        },
      ],
      'final': 'remote',
    },
    'inbounds': [
      {
        'type': 'tun',
        'address': ['172.19.0.1/30', 'fdfe:dcba:9876::1/126'],
        'auto_route': true,
      },
    ],
    'outbounds': [
      {
        'type': 'naive',
        'tag': 'proxy',
        'server': endpoint.server,
        'server_port': endpoint.port,
        'username': endpoint.credentials['username']!,
        'password': endpoint.credentials['password']!,
        'udp_over_tcp': true,
        if (quic) ...{
          'quic': true,
          'quic_congestion_control':
              settings['naiveCongestionControl'] ?? 'bbr',
        },
        'tls': {
          'enabled': true,
          'server_name': settings['serverName'] ?? endpoint.server,
          if (certificate != null && certificate.isNotEmpty)
            'certificate': certificate,
        },
      },
    ],
    'route': {
      'auto_detect_interface': true,
      'default_domain_resolver': 'bootstrap',
      'rules': [
        {'port': 53, 'action': 'hijack-dns'},
      ],
      'final': 'proxy',
    },
  };
  return ShareLink(
    name: endpoint.name,
    uri: '',
    content: '${const JsonEncoder.withIndent('  ').convert(profile)}\n',
    filename: 'Sky-UI-${endpoint.id}.json',
  );
}
