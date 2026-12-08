import 'dart:io';

import 'package:aura_gateway/aura_gateway.dart';
import 'package:shelf/shelf_io.dart' as io;

Future<void> main() async {
  final gateway = Gateway(GatewayConfig.fromEnv());
  final port = int.tryParse(Platform.environment['PORT'] ?? '') ?? 8080;
  final server = await io.serve(gateway.handler, InternetAddress.anyIPv4, port);
  server.autoCompress = false; // keep SSE chunks flowing immediately
  stdout.writeln('aura-gateway listening on :${server.port}');
}
