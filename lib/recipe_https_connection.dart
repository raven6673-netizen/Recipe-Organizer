import 'dart:io';

/// Connect to the DNS address the caller already validated, but negotiate TLS
/// and verify the certificate using the website's original hostname.
Future<ConnectionTask<Socket>> startRecipeHttpsConnection(
  InternetAddress address,
  String hostname,
  int port, {
  SecurityContext? context,
}) async {
  final tcp = await Socket.startConnect(address, port);

  Future<Socket> upgrade() async {
    final socket = await tcp.socket;
    try {
      return await SecureSocket.secure(socket, host: hostname, context: context);
    } catch (_) {
      socket.destroy();
      rethrow;
    }
  }

  return ConnectionTask<Socket>.fromSocket(upgrade(), tcp.cancel);
}
