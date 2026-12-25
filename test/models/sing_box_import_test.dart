import 'dart:convert';

import 'package:fl_clash/models/sing_box_import.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:yaml/yaml.dart';

void main() {
  group('sing-box outbound import', () {
    test('converts VLESS Reality and WebSocket outbounds', () {
      final result = convertSingBoxOutbounds(
        utf8.encode(
          jsonEncode({
            'outbounds': [
              {
                'type': 'vless',
                'tag': 'Reality 🇫🇷',
                'server': 'edge.example',
                'server_port': 443,
                'uuid': '11111111-2222-3333-4444-555555555555',
                'flow': 'xtls-rprx-vision',
                'tls': {
                  'enabled': true,
                  'server_name': 'www.example.org',
                  'reality': {
                    'enabled': true,
                    'public_key': 'public',
                    'short_id': 'a1b2',
                  },
                },
              },
              {
                'type': 'vmess',
                'tag': 'WS node',
                'server': 'ws.example',
                'server_port': 80,
                'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                'transport': {
                  'type': 'ws',
                  'path': '/connect',
                  'headers': {'Host': 'cdn.example'},
                },
              },
            ],
          }),
        ),
      );

      final yaml = loadYaml(utf8.decode(result)) as Map;
      final proxies = yaml['proxies'] as List;
      expect(proxies, hasLength(2));
      expect(proxies.first['type'], 'vless');
      expect(proxies.first['flow'], 'xtls-rprx-vision');
      expect(proxies.first['reality-opts']['public-key'], 'public');
      expect(proxies.first['servername'], 'www.example.org');
      expect(proxies.last['type'], 'vmess');
      expect(proxies.last['ws-opts']['path'], '/connect');
    });

    test('preserves non sing-box configs for existing import flow', () {
      final original = utf8.encode('proxies:\n  - name: Node\n    type: ss\n');
      expect(convertSingBoxOutbounds(original), original);
    });

    test('rejects unsupported outbound rather than silently dropping it', () {
      expect(
        () => convertSingBoxOutbounds(
          utf8.encode(
            jsonEncode({
              'outbounds': [
                {
                  'type': 'shadowtls',
                  'tag': 'node',
                  'server': 'x',
                  'server_port': 443,
                },
              ],
            }),
          ),
        ),
        throwsFormatException,
      );
    });

    test('rejects ignored settings on direct, block, and dns outbounds', () {
      for (final type in ['direct', 'block', 'dns']) {
        expect(
          () => convertSingBoxOutbounds(
            utf8.encode(
              jsonEncode({
                'outbounds': [
                  {
                    'type': type,
                    'tag': type,
                    'tls': {'enabled': true},
                  },
                ],
              }),
            ),
          ),
          throwsFormatException,
        );
      }
    });

    test('rejects full sing-box configs instead of dropping route and DNS', () {
      expect(
        () => convertSingBoxOutbounds(
          utf8.encode(
            jsonEncode({
              'outbounds': [
                {'type': 'direct', 'tag': 'direct'},
                {
                  'type': 'vless',
                  'tag': 'node',
                  'server': 'x',
                  'server_port': 443,
                  'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                },
              ],
              'route': {'final': 'direct'},
              'dns': {'servers': []},
            }),
          ),
        ),
        throwsFormatException,
      );
    });

    test('rejects unknown transport instead of silently ignoring it', () {
      expect(
        () => convertSingBoxOutbounds(
          utf8.encode(
            jsonEncode({
              'outbounds': [
                {
                  'type': 'vless',
                  'tag': 'node',
                  'server': 'x',
                  'server_port': 443,
                  'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                  'transport': {'type': 'httpupgrade'},
                },
              ],
            }),
          ),
        ),
        throwsFormatException,
      );
    });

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

    test('rejects malformed protocol-specific field types', () {
      for (final outbound in [
        {
          'type': 'vmess',
          'tag': 'node',
          'server': 'x',
          'server_port': 443,
          'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
          'alter_id': 'zero',
        },
        {
          'type': 'vless',
          'tag': 'node',
          'server': 'x',
          'server_port': 443,
          'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
          'flow': 42,
        },
        {
          'type': 'hysteria2',
          'tag': 'node',
          'server': 'x',
          'server_port': 443,
          'password': 'secret',
          'up_mbps': 0,
        },
        {
          'type': 'tuic',
          'tag': 'node',
          'server': 'x',
          'server_port': 443,
          'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
          'password': 'secret',
          'congestion_control': true,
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

    test('rejects unsupported outbound settings instead of dropping them', () {
      expect(
        () => convertSingBoxOutbounds(
          utf8.encode(
            jsonEncode({
              'outbounds': [
                {
                  'type': 'vless',
                  'tag': 'node',
                  'server': 'x',
                  'server_port': 443,
                  'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                  'multiplex': {'enabled': true},
                },
              ],
            }),
          ),
        ),
        throwsFormatException,
      );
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

    test('rejects empty TLS server name and Reality public key', () {
      for (final tls in [
        {'enabled': true, 'server_name': ''},
        {
          'enabled': true,
          'reality': {'enabled': true, 'public_key': ''},
        },
      ]) {
        expect(
          () => convertSingBoxOutbounds(
            utf8.encode(
              jsonEncode({
                'outbounds': [
                  {
                    'type': 'vless',
                    'tag': 'node',
                    'server': 'x',
                    'server_port': 443,
                    'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                    'tls': tls,
                  },
                ],
              }),
            ),
          ),
          throwsFormatException,
        );
      }
    });

    test('requires enabled TLS for Hysteria2 and TUIC', () {
      for (final outbound in [
        {
          'type': 'hysteria2',
          'tag': 'hy2',
          'server': 'x',
          'server_port': 443,
          'password': 'secret',
        },
        {
          'type': 'hysteria2',
          'tag': 'hy2',
          'server': 'x',
          'server_port': 443,
          'password': 'secret',
          'tls': {'enabled': false},
        },
        {
          'type': 'tuic',
          'tag': 'tuic',
          'server': 'x',
          'server_port': 443,
          'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
          'password': 'secret',
        },
        {
          'type': 'tuic',
          'tag': 'tuic',
          'server': 'x',
          'server_port': 443,
          'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
          'password': 'secret',
          'tls': {'enabled': false},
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

    test('rejects Reality enabled without TLS or public key', () {
      for (final tls in [
        {
          'enabled': false,
          'reality': {'enabled': true, 'public_key': 'key'},
        },
        {
          'enabled': true,
          'reality': {'enabled': true},
        },
      ]) {
        expect(
          () => convertSingBoxOutbounds(
            utf8.encode(
              jsonEncode({
                'outbounds': [
                  {
                    'type': 'vless',
                    'tag': 'node',
                    'server': 'x',
                    'server_port': 443,
                    'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                    'tls': tls,
                  },
                ],
              }),
            ),
          ),
          throwsFormatException,
        );
      }
    });

    test('rejects non-string WebSocket header values and HTTP hosts', () {
      for (final transport in [
        {
          'type': 'ws',
          'headers': {'Host': 123},
        },
        {
          'type': 'http',
          'host': ['valid.example', 42],
        },
      ]) {
        expect(
          () => convertSingBoxOutbounds(
            utf8.encode(
              jsonEncode({
                'outbounds': [
                  {
                    'type': 'vmess',
                    'tag': 'node',
                    'server': 'x',
                    'server_port': 443,
                    'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                    'transport': transport,
                  },
                ],
              }),
            ),
          ),
          throwsFormatException,
        );
      }
    });

    test('rejects blank and duplicate outbound tags', () {
      for (final outbounds in [
        [
          {
            'type': 'vless',
            'tag': '',
            'server': 'x',
            'server_port': 443,
            'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
          },
        ],
        [
          {
            'type': 'vless',
            'tag': 'same',
            'server': 'x',
            'server_port': 443,
            'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
          },
          {
            'type': 'trojan',
            'tag': 'same',
            'server': 'y',
            'server_port': 443,
            'password': 'secret',
          },
        ],
      ]) {
        expect(
          () => convertSingBoxOutbounds(
            utf8.encode(jsonEncode({'outbounds': outbounds})),
          ),
          throwsFormatException,
        );
      }
    });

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

    test('rejects generated proxy names colliding with explicit tags', () {
      expect(
        () => convertSingBoxOutbounds(
          utf8.encode(
            jsonEncode({
              'outbounds': [
                {
                  'type': 'vless',
                  'server': 'x',
                  'server_port': 443,
                  'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                },
                {
                  'type': 'trojan',
                  'tag': 'trojan_2',
                  'server': 'y',
                  'server_port': 443,
                  'password': 'secret',
                },
              ],
            }),
          ),
        ),
        throwsFormatException,
      );
    });

    test('converts Shadowsocks, Trojan, and TUIC outbounds', () {
      final result = convertSingBoxOutbounds(
        utf8.encode(
          jsonEncode({
            'outbounds': [
              {
                'type': 'shadowsocks',
                'tag': 'ss',
                'server': 'ss.example',
                'server_port': 8388,
                'method': '2022-blake3-aes-128-gcm',
                'password': 'ss-secret',
              },
              {
                'type': 'trojan',
                'tag': 'trojan',
                'server': 'trojan.example',
                'server_port': 443,
                'password': 'trojan-secret',
                'tls': {'enabled': true, 'server_name': 'trojan.example'},
              },
              {
                'type': 'tuic',
                'tag': 'tuic',
                'server': 'tuic.example',
                'server_port': 443,
                'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                'password': 'tuic-secret',
                'tls': {'enabled': true},
                'congestion_control': 'bbr',
              },
            ],
          }),
        ),
      );

      final proxies = (loadYaml(utf8.decode(result)) as Map)['proxies'] as List;
      expect(proxies, hasLength(3));
      expect(proxies[0]['type'], 'ss');
      expect(proxies[0]['cipher'], '2022-blake3-aes-128-gcm');
      expect(proxies[0]['password'], 'ss-secret');
      expect(proxies[1]['type'], 'trojan');
      expect(proxies[1]['password'], 'trojan-secret');
      expect(proxies[1]['tls'], isTrue);
      expect(proxies[1]['servername'], 'trojan.example');
      expect(proxies[2]['type'], 'tuic');
      expect(proxies[2]['uuid'], 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee');
      expect(proxies[2]['congestion-control'], 'bbr');
      expect(proxies[2]['tls'], isTrue);
    });

    test('maps gRPC and HTTP transports without dropping supported fields', () {
      final result = convertSingBoxOutbounds(
        utf8.encode(
          jsonEncode({
            'outbounds': [
              {
                'type': 'vless',
                'tag': 'grpc',
                'server': 'grpc.example',
                'server_port': 443,
                'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
                'transport': {'type': 'grpc', 'service_name': 'edge'},
              },
              {
                'type': 'vmess',
                'tag': 'http',
                'server': 'http.example',
                'server_port': 443,
                'uuid': 'bbbbbbbb-cccc-dddd-eeee-ffffffffffff',
                'transport': {
                  'type': 'http',
                  'path': '/tunnel',
                  'host': ['cdn.example', 'backup.example'],
                },
              },
            ],
          }),
        ),
      );

      final proxies = (loadYaml(utf8.decode(result)) as Map)['proxies'] as List;
      expect(proxies[0]['network'], 'grpc');
      expect(proxies[0]['grpc-opts']['grpc-service-name'], 'edge');
      expect(proxies[1]['network'], 'h2');
      expect(proxies[1]['h2-opts']['path'], ['/tunnel']);
      expect(proxies[1]['h2-opts']['host'], ['cdn.example', 'backup.example']);
    });

    test('rejects malformed outbound entries', () {
      expect(
        () => convertSingBoxOutbounds(
          utf8.encode(
            jsonEncode({
              'outbounds': [null],
            }),
          ),
        ),
        throwsFormatException,
      );
    });

    test('rejects malformed nested TLS and transport field types', () {
      final invalidTls = utf8.encode(
        jsonEncode({
          'outbounds': [
            {
              'type': 'vless',
              'tag': 'node',
              'server': 'x',
              'server_port': 443,
              'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
              'tls': {'enabled': true, 'server_name': 123},
            },
          ],
        }),
      );
      expect(() => convertSingBoxOutbounds(invalidTls), throwsFormatException);

      final invalidHeaders = utf8.encode(
        jsonEncode({
          'outbounds': [
            {
              'type': 'vmess',
              'tag': 'node',
              'server': 'x',
              'server_port': 443,
              'uuid': 'aaaaaaaa-bbbb-cccc-dddd-eeeeeeeeeeee',
              'transport': {'type': 'ws', 'headers': 'not-a-map'},
            },
          ],
        }),
      );
      expect(
        () => convertSingBoxOutbounds(invalidHeaders),
        throwsFormatException,
      );
    });
  });
}
