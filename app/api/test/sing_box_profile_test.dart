import 'dart:convert';

import 'package:sky_ui_api/src/application/access/records.dart';
import 'package:sky_ui_api/src/application/subscriptions/sing_box_profile.dart';
import 'package:sky_ui_shared/sky_ui_shared.dart';
import 'package:test/test.dart';

void main() {
  for (final quic in [false, true]) {
    test(
      'Naive file round-trips recipient access for HTTP/${quic ? 3 : 2}',
      () {
        final endpoint = ClientEndpoint(
          id: 'grant_test',
          name: 'Мой профиль',
          protocolId: 'naive',
          server: 'ingress.example.com',
          port: 8443,
          settings: {
            'transport': quic ? 'HTTP/3' : 'HTTP/2',
            'serverName': 'cert.example.com',
            'security': 'TLS',
            if (quic) 'naiveCongestionControl': 'cubic',
            if (quic) 'tlsCertificate': 'test certificate chain',
          },
          credentials: const {'username': 'user', 'password': 'a":/?#b'},
        );
        final file = ShareLink.fromJson(singBoxNaiveFile(endpoint).toJson());
        expect(file.name, endpoint.name);
        expect(file.filename, 'Sky-UI-grant_test.json');
        final profile = jsonDecode(file.content!) as Map;
        final outbound = (profile['outbounds'] as List).single as Map;
        expect(profile['inbounds'].single['type'], 'tun');
        expect(profile['route']['final'], outbound['tag']);
        expect(outbound['type'], 'naive');
        expect(outbound['server'], endpoint.server);
        expect(outbound['server_port'], endpoint.port);
        expect(outbound['username'], endpoint.credentials['username']);
        expect(outbound['password'], endpoint.credentials['password']);
        expect(outbound['tls'], {
          'enabled': true,
          'server_name': 'cert.example.com',
          if (quic) 'certificate': 'test certificate chain',
        });
        expect(outbound['quic'] ?? false, quic);
        expect(outbound['quic_congestion_control'], quic ? 'cubic' : isNull);
      },
    );
  }
}
