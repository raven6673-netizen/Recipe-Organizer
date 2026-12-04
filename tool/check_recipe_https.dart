import 'dart:convert';
import 'dart:io';

import 'package:recipe_organizer/recipe_https_connection.dart';

Future<void> main(List<String> args) async {
  final serverContext = SecurityContext()
    ..useCertificateChain(args[0])
    ..usePrivateKey(args[1]);
  final clientContext = SecurityContext()..setTrustedCertificates(args[0]);
  final server = await HttpServer.bindSecure(InternetAddress.loopbackIPv4, 0, serverContext);
  var received = 0;
  server.listen((request) async {
    received++;
    request.response.write('recipe over TLS');
    await request.response.close();
  }, onError: (Object _) {});

  Future<String> fetch(String host, {SecurityContext? trusted}) async {
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
    client.connectionFactory = (uri, _, __) => startRecipeHttpsConnection(
      InternetAddress.loopbackIPv4, uri.host, uri.port, context: trusted,
    );
    try {
      final request = await client.getUrl(Uri(scheme: 'https', host: host, port: server.port, path: '/recipe'));
      final response = await request.close();
      return await response.transform(utf8.decoder).join();
    } finally {
      client.close(force: true);
    }
  }

  Future<void> mustReject(String host, {SecurityContext? trusted}) async {
    try {
      await fetch(host, trusted: trusted).timeout(const Duration(seconds: 6));
    } on HandshakeException {
      return;
    }
    throw StateError('Expected an invalid TLS certificate to be rejected.');
  }

  try {
    final body = await fetch('recipe-test.invalid', trusted: clientContext)
        .timeout(const Duration(seconds: 6));
    if (body != 'recipe over TLS') throw StateError('Unexpected HTTPS response.');
    await mustReject('other-name.invalid', trusted: clientContext);
    await mustReject('recipe-test.invalid');
    if (received != 1) throw StateError('An unauthenticated request reached HTTP.');
    stdout.writeln('HTTPS request succeeded; incorrect hostname and untrusted issuer were rejected.');
  } finally {
    await server.close(force: true);
  }
}
