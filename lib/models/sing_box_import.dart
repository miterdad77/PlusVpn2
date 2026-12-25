import 'dart:convert';
import 'dart:typed_data';

Map<String, Object?> _convertHysteria2Obfs(Map obfs) {
  final unsupportedKeys = obfs.keys
      .where((key) => !const {'type', 'password'}.contains(key))
      .map((key) => key.toString())
      .toList();
  if (unsupportedKeys.isNotEmpty) {
    throw FormatException(
      'Unsupported sing-box Hysteria2 obfuscation settings: '
      '${unsupportedKeys.join(', ')}',
    );
  }
  if (obfs['type'] != 'salamander') {
    throw FormatException(
      'Unsupported sing-box Hysteria2 obfuscation: ${obfs['type']}',
    );
  }
  final password = obfs['password'];
  if (password is! String || password.isEmpty) {
    throw const FormatException(
      'Missing sing-box Hysteria2 salamander obfuscation password',
    );
  }
  return {'obfs': 'salamander', 'obfs-password': password};
}

void _validateSingBoxOutboundKeys(Map item, String type) {
    const supportedOutboundKeys = {
      'type',
      'tag',
      'server',
      'server_port',
      'method',
      'password',
      'uuid',
      'alter_id',
      'security',
      'flow',
      'tls',
      'transport',
      'obfs',
      'up_mbps',
      'down_mbps',
      'congestion_control',
    };
    final unsupportedOutboundKeys = item.keys
        .where((key) => !supportedOutboundKeys.contains(key))
        .map((key) => key.toString())
        .toList();
    if (unsupportedOutboundKeys.isNotEmpty) {
      throw FormatException(
        'Unsupported sing-box outbound settings for $type: '
        '${unsupportedOutboundKeys.join(', ')}',
      );
    }
    final protocolKeys = switch (type) {
      'shadowsocks' => {
        'type',
        'tag',
        'server',
        'server_port',
        'method',
        'password',
      },
      'vmess' => {
        'type',
        'tag',
        'server',
        'server_port',
        'uuid',
        'alter_id',
        'security',
        'tls',
        'transport',
      },
      'vless' => {
        'type',
        'tag',
        'server',
        'server_port',
        'uuid',
        'flow',
        'tls',
        'transport',
      },
      'trojan' => {
        'type',
        'tag',
        'server',
        'server_port',
        'password',
        'tls',
        'transport',
      },
      'hysteria2' => {
        'type',
        'tag',
        'server',
        'server_port',
        'password',
        'tls',
        'obfs',
        'up_mbps',
        'down_mbps',
      },
      'tuic' => {
        'type',
        'tag',
        'server',
        'server_port',
        'uuid',
        'password',
        'tls',
        'congestion_control',
      },
      'direct' || 'block' || 'dns' || 'selector' || 'urltest' => {
        'type',
        'tag',
        'server',
        'server_port',
        'method',
        'password',
        'uuid',
        'alter_id',
        'security',
        'flow',
        'tls',
        'transport',
        'obfs',
        'up_mbps',
        'down_mbps',
        'congestion_control',
      },
      _ => <String>{'type', 'tag', 'server', 'server_port'},
    };
    final incompatibleKeys = item.keys
        .where((key) => !protocolKeys.contains(key))
        .map((key) => key.toString())
        .toList();
    if (incompatibleKeys.isNotEmpty) {
      throw FormatException(
        'Settings incompatible with sing-box $type outbound: '
        '${incompatibleKeys.join(', ')}',
      );
    }
}
void _validateSingBoxOutboundFields(Map item, String type) {
    final requiredStringFields = switch (type) {
      'shadowsocks' => ['method', 'password'],
      'vmess' || 'vless' => ['uuid'],
      'trojan' || 'hysteria2' => ['password'],
      'tuic' => ['uuid', 'password'],
      _ => const <String>[],
    };
    for (final field in requiredStringFields) {
      final value = item[field];
      if (value is! String || value.isEmpty) {
        throw FormatException('Missing or invalid sing-box $field for $type');
      }
    }
    if (type == 'hysteria2' && item['obfs'] != null && item['obfs'] is! Map) {
      throw const FormatException(
        'Invalid sing-box Hysteria2 obfuscation settings',
      );
    }
    if (type == 'vmess') {
      if (item['alter_id'] != null && item['alter_id'] is! int) {
        throw const FormatException('Invalid sing-box VMess alter_id');
      }
      if (item['security'] != null &&
          (item['security'] is! String ||
              (item['security'] as String).isEmpty)) {
        throw const FormatException('Invalid sing-box VMess security');
      }
    }
    if (type == 'vless' && item['flow'] != null && item['flow'] is! String) {
      throw const FormatException('Invalid sing-box VLESS flow');
    }
    if (type == 'tuic' &&
        item['congestion_control'] != null &&
        item['congestion_control'] is! String) {
      throw const FormatException('Invalid sing-box TUIC congestion_control');
    }
    if (type == 'hysteria2') {
      for (final field in ['up_mbps', 'down_mbps']) {
        final value = item[field];
        if (value != null && (value is! int || value <= 0)) {
          throw FormatException('Invalid sing-box Hysteria2 $field');
        }
      }
    }
}
void _applySingBoxTls(Map item, String type, Map<String, Object?> node) {
    final tls = item['tls'];
    if (const {'hysteria2', 'tuic'}.contains(type) &&
        (tls is! Map || tls['enabled'] != true)) {
      throw FormatException(
        'sing-box $type requires TLS to be enabled for Clash import',
      );
    }
    if (tls != null && tls is! Map) {
      throw FormatException('Invalid sing-box TLS settings for $type');
    }
    if (tls is Map) {
      if (tls['enabled'] != null && tls['enabled'] is! bool) {
        throw FormatException('Invalid sing-box TLS enabled flag for $type');
      }
      if (tls['server_name'] != null &&
          (tls['server_name'] is! String ||
              (tls['server_name'] as String).isEmpty)) {
        throw FormatException('Invalid sing-box TLS server_name for $type');
      }
      if (tls['insecure'] != null && tls['insecure'] is! bool) {
        throw FormatException('Invalid sing-box TLS insecure flag for $type');
      }
      final unsupportedTlsKeys = tls.keys
          .where(
            (key) => !const {
              'enabled',
              'server_name',
              'insecure',
              'reality',
            }.contains(key),
          )
          .map((key) => key.toString())
          .toList();
      if (unsupportedTlsKeys.isNotEmpty) {
        throw FormatException(
          'Unsupported sing-box TLS settings: ${unsupportedTlsKeys.join(', ')}',
        );
      }
      final reality = tls['reality'];
      if (reality != null && type != 'vless') {
        throw FormatException(
          'sing-box Reality TLS is only mapped for VLESS, not $type',
        );
      }
      if (reality != null && reality is! Map) {
        throw FormatException('Invalid sing-box Reality settings for $type');
      }
      if (reality is Map) {
        if (reality['enabled'] == true && tls['enabled'] != true) {
          throw const FormatException(
            'sing-box Reality requires TLS to be enabled',
          );
        }
        if (reality['enabled'] == true &&
            (reality['public_key'] is! String ||
                (reality['public_key'] as String).isEmpty)) {
          throw const FormatException(
            'Incomplete sing-box Reality TLS: public_key',
          );
        }
        if (reality['enabled'] != null && reality['enabled'] is! bool) {
          throw FormatException(
            'Invalid sing-box Reality enabled flag for $type',
          );
        }
        if (reality['public_key'] != null && reality['public_key'] is! String) {
          throw FormatException(
            'Invalid sing-box Reality public_key for $type',
          );
        }
        if (reality['short_id'] != null && reality['short_id'] is! String) {
          throw FormatException('Invalid sing-box Reality short_id for $type');
        }
        final unsupportedRealityKeys = reality.keys
            .where(
              (key) =>
                  !const {'enabled', 'public_key', 'short_id'}.contains(key),
            )
            .map((key) => key.toString())
            .toList();
        if (unsupportedRealityKeys.isNotEmpty) {
          throw FormatException(
            'Unsupported sing-box Reality settings: ${unsupportedRealityKeys.join(', ')}',
          );
        }
      }
    }
    if (tls is Map && tls['enabled'] == true) {
      node['tls'] = true;
      if (tls['server_name'] != null) node['servername'] = tls['server_name'];
      if (tls['insecure'] == true) node['skip-cert-verify'] = true;
      final reality = tls['reality'];
      if (reality is Map && reality['enabled'] == true) {
        if (reality['public_key'] == null) {
          throw const FormatException(
            'Incomplete sing-box Reality TLS: public_key',
          );
        }
        node['reality-opts'] = {
          'public-key': reality['public_key'],
          if (reality['short_id'] != null) 'short-id': reality['short_id'],
        };
      }
    }
}
void _applySingBoxTransport(Map item, String type, Map<String, Object?> node) {
    final transport = item['transport'];
    if (transport != null && transport is! Map) {
      throw FormatException('Invalid sing-box transport settings for $type');
    }
    if (transport is Map) {
      if (!const {'vmess', 'vless', 'trojan'}.contains(type)) {
        throw FormatException('sing-box transport is not supported for $type');
      }
      if (transport['type'] is! String) {
        throw FormatException('Missing sing-box transport type for $type');
      }
      if (transport['path'] != null && transport['path'] is! String) {
        throw FormatException('Invalid sing-box transport path for $type');
      }
      if (transport['headers'] != null && transport['headers'] is! Map) {
        throw FormatException('Invalid sing-box WebSocket headers for $type');
      }
      if (transport['headers'] is Map &&
          (transport['headers'] as Map).entries.any(
            (entry) => entry.key is! String || entry.value is! String,
          )) {
        throw FormatException(
          'Invalid sing-box WebSocket header values for $type',
        );
      }
      if (transport['service_name'] != null &&
          transport['service_name'] is! String) {
        throw FormatException('Invalid sing-box gRPC service_name for $type');
      }
      if (transport['host'] != null && transport['host'] is! List) {
        throw FormatException('Invalid sing-box HTTP transport host for $type');
      }
      if (transport['host'] is List &&
          (transport['host'] as List).any((host) => host is! String)) {
        throw FormatException(
          'Invalid sing-box HTTP transport host entries for $type',
        );
      }
      final transportType = transport['type'];
      final supportedTransportKeys = switch (transportType) {
        'ws' => {'type', 'path', 'headers'},
        'grpc' => {'type', 'service_name'},
        'http' => {'type', 'path', 'host'},
        _ => {'type'},
      };
      final unsupportedTransportKeys = transport.keys
          .where((key) => !supportedTransportKeys.contains(key))
          .map((key) => key.toString())
          .toList();
      if (unsupportedTransportKeys.isNotEmpty) {
        throw FormatException(
          'Unsupported sing-box transport settings: ${unsupportedTransportKeys.join(', ')}',
        );
      }
      switch (transport['type']) {
        case 'ws':
          node['network'] = 'ws';
          node['ws-opts'] = {
            if (transport['path'] != null) 'path': transport['path'],
            if (transport['headers'] is Map) 'headers': transport['headers'],
          };
        case 'grpc':
          node['network'] = 'grpc';
          node['grpc-opts'] = {
            if (transport['service_name'] != null)
              'grpc-service-name': transport['service_name'],
          };
        case 'http':
          node['network'] = 'h2';
          node['h2-opts'] = {
            if (transport['path'] != null) 'path': [transport['path']],
            if (transport['host'] is List) 'host': transport['host'],
          };
        default:
          throw FormatException(
            'Unsupported sing-box transport: ${transport['type']}',
          );
      }
    }
}

/// Converts common sing-box outbound-only JSON files into a Clash-compatible
/// proxy list. Unsupported outbounds are rejected instead of silently dropped.
Uint8List convertSingBoxOutbounds(Uint8List bytes) {
  final Object? decoded;
  try {
    decoded = jsonDecode(utf8.decode(bytes));
  } on FormatException {
    return bytes;
  }
  if (decoded is! Map || decoded['outbounds'] is! List) return bytes;
  // This converter only maps proxy outbounds. Reject full sing-box configs so
  // routes, DNS, inbounds and experimental settings are never lost silently.
  final unsupportedRootKeys = decoded.keys
      .where((key) => key != 'outbounds')
      .map((key) => key.toString())
      .toList();
  if (unsupportedRootKeys.isNotEmpty) {
    throw FormatException(
      'Full sing-box config is not supported yet; omitted settings: '
      '${unsupportedRootKeys.join(', ')}',
    );
  }
  final outbounds = decoded['outbounds'] as List;
  final proxies = <Map<String, Object?>>[];
  final tags = <String>{};
  for (final (index, item) in outbounds.indexed) {
    if (item is! Map || item['type'] is! String) {
      throw FormatException('Invalid sing-box outbound at index $index');
    }
    final type = item['type'] as String;
    final tag = item['tag'];
    if (tag != null && (tag is! String || tag.trim().isEmpty)) {
      throw FormatException('Invalid sing-box outbound tag at index $index');
    }
    if (tag is String && !tags.add(tag)) {
      throw FormatException('Duplicate sing-box outbound tag: $tag');
    }
    final server = item['server'];
    final serverPort = item['server_port'];
    if (const {
      'direct',
      'block',
      'dns',
      'selector',
      'urltest',
    }.contains(type)) {
      // These types have their own handling below and need no server endpoint.
    } else if (server is! String ||
        server.trim().isEmpty ||
        serverPort is! int ||
        serverPort < 1 ||
        serverPort > 65535) {
      throw FormatException(
        'Invalid sing-box server/server_port for $type at index $index',
      );
    }
    const supportedOutboundKeys = {
      'type',
      'tag',
      'server',
      'server_port',
      'method',
      'password',
      'uuid',
      'alter_id',
      'security',
      'flow',
      'tls',
      'transport',
      'obfs',
      'up_mbps',
      'down_mbps',
      'congestion_control',
    };
    _validateSingBoxOutboundKeys(item, type);
    if (const {'selector', 'urltest'}.contains(type)) {
      throw FormatException(
        'sing-box outbound groups ($type) are not supported; '
        'import individual proxy outbounds or a Clash profile',
      );
    }
    if (const {'direct', 'block', 'dns'}.contains(type)) {
      final extraKeys = item.keys
          .where((key) => !const {'type', 'tag'}.contains(key))
          .map((key) => key.toString())
          .toList();
      if (extraKeys.isNotEmpty) {
        throw FormatException(
          'Unsupported sing-box $type outbound settings: '
          '${extraKeys.join(', ')}',
        );
      }
      continue;
    }
    _validateSingBoxOutboundFields(item, type);
    final proxyName =
        item['tag']?.toString() ?? '${type}_${proxies.length + 1}';
    if (proxies.any((proxy) => proxy['name'] == proxyName)) {
      throw FormatException('Duplicate generated Clash proxy name: $proxyName');
    }
    final node = <String, Object?>{
      'name': proxyName,
      'server': item['server'],
      'port': item['server_port'],
    };
    switch (type) {
      case 'shadowsocks':
        node.addAll({
          'type': 'ss',
          'cipher': item['method'],
          'password': item['password'],
        });
      case 'vmess':
        node.addAll({
          'type': 'vmess',
          'uuid': item['uuid'],
          'alterId': item['alter_id'] ?? 0,
          'cipher': item['security'] ?? 'auto',
        });
      case 'vless':
        node.addAll({
          'type': 'vless',
          'uuid': item['uuid'],
          if (item['flow'] != null) 'flow': item['flow'],
        });
      case 'trojan':
        node.addAll({'type': 'trojan', 'password': item['password']});
      case 'hysteria2':
        node.addAll({
          'type': 'hysteria2',
          'password': item['password'],
          if (item['obfs'] is Map)
            ..._convertHysteria2Obfs(item['obfs'] as Map),
          if (item['up_mbps'] != null) 'up': '${item['up_mbps']} Mbps',
          if (item['down_mbps'] != null) 'down': '${item['down_mbps']} Mbps',
        });
      case 'tuic':
        node.addAll({
          'type': 'tuic',
          'uuid': item['uuid'],
          'password': item['password'],
          if (item['congestion_control'] != null)
            'congestion-control': item['congestion_control'],
        });
      default:
        throw FormatException('Unsupported sing-box outbound: $type');
    }
    if (node.values.any((value) => value == null)) {
      throw FormatException('Incomplete sing-box outbound: $type');
    }
    _applySingBoxTls(item, type, node);
    _applySingBoxTransport(item, type, node);
    proxies.add(node);
  }
  if (proxies.isEmpty)
    throw const FormatException('No supported sing-box outbounds found');
  return Uint8List.fromList(utf8.encode(jsonEncode({'proxies': proxies})));
}
