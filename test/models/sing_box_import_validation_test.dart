import 'dart:convert';

import 'package:fl_clash/models/sing_box_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('sing-box outbound validation', () {
    test('preserves Hysteria2 auth and salamander obfuscation separately', () {
      final result = convertSingBoxOutbounds(
        utf8.encode(
          jsonEncode({
            'outbounds': [
              {
                'type': 'hysteria2',
                'tag': 'hy2',
                'server': 'h.example',
                'server_port': 443,
                'password': 'auth-secret',
                'tls': {'enabled': true},
                'obfs': {'type': 'salamander', 'password': 'obfs-secret'},
              },
            ],
          }),
        ),
      );
      final proxies = (loadYaml(utf8.decode(result)) as Map)['proxies'] as List;
      expect(proxies.single['password'], 'auth-secret');
      expect(proxies.single['obfs'], 'salamander');
      expect(proxies.single['obfs-password'], 'obfs-secret');
    });

    test(
      'rejects unknown Hysteria2 obfuscation types and missing passwords',
      () {
        for (final obfs in [
          {'type': 'unknown', 'password': 'secret'},
          {'type': 'salamander'},
          {'type': 'salamander', 'password': ''},
          {'type': 'salamander', 'password': 'secret', 'extra': true},
        ]) {
          expect(
            () => convertSingBoxOutbounds(
              utf8.encode(
                jsonEncode({
                  'outbounds': [
                    {
                      'type': 'hysteria2',
                      'tag': 'hy2',
                      'server': 'h.example',
                      'server_port': 443,
                      'password': 'auth-secret',
                      'tls': {'enabled': true},
                      'obfs': obfs,
                    },
                  ],
                }),
              ),
            ),
            throwsFormatException,
          );
        }
      },
    );

    test(
      'rejects selector and urltest groups that would be lost in flat import',
      () {
        for (final type in ['selector', 'urltest']) {
          expect(
            () => convertSingBoxOutbounds(
              utf8.encode(
                jsonEncode({
                  'outbounds': [
                    {
                      'type': type,
                      'tag': 'auto',
                      'outbounds': ['node'],
                    },
                    {
                      'type': 'vless',
                      'tag': 'node',
                      'server': 'x',
                      'server_port': 443,
                      'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                    },
                  ],
                }),
              ),
            ),
            throwsFormatException,
          );
        }
      },
    );

    test('rejects fields that belong to a different outbound protocol', () {
      for (final outbound in [
        {
          'type': 'shadowsocks',
          'tag': 'ss',
          'server': 'x',
          'server_port': 443,
          'method': 'aes-128-gcm',
          'password': 'secret',
          'uuid': 'not-used',
        },
        {
          'type': 'vmess',
          'tag': 'vmess',
          'server': 'x',
          'server_port': 443,
          'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
          'flow': 'not-used',
        },
        {
          'type': 'vless',
          'tag': 'vless',
          'server': 'x',
          'server_port': 443,
          'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
          'alter_id': 0,
        },
        {
          'type': 'trojan',
          'tag': 'trojan',
          'server': 'x',
          'server_port': 443,
          'password': 'secret',
          'security': 'auto',
        },
        {
          'type': 'hysteria2',
          'tag': 'hy2',
          'server': 'x',
          'server_port': 443,
          'password': 'secret',
          'congestion_control': 'bbr',
          'tls': {'enabled': true},
        },
        {
          'type': 'tuic',
          'tag': 'tuic',
          'server': 'x',
          'server_port': 443,
          'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
          'password': 'secret',
          'obfs': {'type': 'salamander', 'password': 'secret'},
          'tls': {'enabled': true},
        },
      ]) {
        expect(
          () => convertSingBoxOutbounds(
            utf8.encode(
              jsonEncode({
                'outbounds': [outbound],
              }),
            ),
          ),
          throwsFormatException,
        );
      }
    });

    test('rejects Reality and transport options on incompatible protocols', () {
      for (final outbound in [
        {
          'type': 'trojan',
          'tag': 'node',
          'server': 'x',
          'server_port': 443,
          'password': 'secret',
          'tls': {
            'enabled': true,
            'reality': {'enabled': true, 'public_key': 'key'},
          },
        },
        {
          'type': 'shadowsocks',
          'tag': 'node',
          'server': 'x',
          'server_port': 443,
          'method': 'aes-128-gcm',
          'password': 'secret',
          'transport': {'type': 'ws', 'path': '/path'},
        },
      ]) {
        expect(
          () => convertSingBoxOutbounds(
            utf8.encode(
              jsonEncode({
                'outbounds': [outbound],
              }),
            ),
          ),
          throwsFormatException,
        );
      }
    });
  });
}
