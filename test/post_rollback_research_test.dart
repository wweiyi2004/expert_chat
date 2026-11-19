import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:dartssh2/dartssh2.dart';
import 'package:expert_chat/data/research/ssh_profile.dart';
import 'package:expert_chat/domain/research/research_ssh_client.dart';
import 'package:expert_chat/domain/research/research_ssh_client_io.dart' as io;
import 'package:expert_chat/domain/research/tmux_service.dart';
import 'package:flutter_test/flutter_test.dart';

class _FakeDartSshClient implements SSHClient {
  final authCompleter = Completer<void>();
  Future<SSHSession>? shellFuture;
  SSHHostkeyVerifyHandler? verifyHostKey;
  bool closed = false;

  @override
  Future<void> get authenticated => authCompleter.future;

  @override
  Future<SSHSession> execute(
    String command, {
    SSHPtyConfig? pty,
    SSHX11Config? x11,
    Map<String, String>? environment,
  }) => shellFuture!;

  @override
  void close() {
    closed = true;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} not faked');
}

class _FakeShellSession implements SSHSession {
  @override
  Stream<Uint8List> get stdout async* {
    yield Uint8List.fromList(utf8.encode('\x1eexpert-chat-tty:/dev/pts/7\x1f'));
  }

  @override
  Stream<Uint8List> get stderr => const Stream.empty();

  @override
  Future<void> get done => Completer<void>().future;

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} not faked');
}

class _FakeExecSession implements SSHSession {
  _FakeExecSession(this.exitCode);

  @override
  final int? exitCode;

  @override
  Stream<Uint8List> get stdout async* {
    yield Uint8List.fromList(utf8.encode('ok'));
  }

  @override
  Stream<Uint8List> get stderr => const Stream.empty();

  @override
  Future<void> get done => Future.value();

  @override
  void close() {}

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} not faked');
}

class _RejectedWriteClient implements ResearchSshClient {
  @override
  bool write(List<int> data) => false;

  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw UnimplementedError('${invocation.memberName} not faked');
}

Future<ServerSocket> _silentListener({List<Socket>? accepted}) async {
  final server = await ServerSocket.bind('127.0.0.1', 0);
  server.listen((socket) {
    accepted?.add(socket);
    // Deliberately never write an SSH identification string.
  });
  return server;
}

SshProfile _profile(ServerSocket server) => SshProfile(
  id: 'post-rollback',
  name: 'post-rollback',
  host: '127.0.0.1',
  port: server.port,
  username: 'u',
);

({io.ResearchSshClientIo client, _FakeDartSshClient fake, Future<void> created})
_newIoWithFake() {
  final fake = _FakeDartSshClient();
  final created = Completer<void>();
  final client = io.ResearchSshClientIo()
    ..debugSshClientFactory =
        (
          socket, {
          required username,
          required identities,
          onPasswordRequest,
          onVerifyHostKey,
        }) {
          fake.verifyHostKey = onVerifyHostKey;
          created.complete();
          return fake;
        };
  return (client: client, fake: fake, created: created.future);
}

Future<void> _startConnect(
  io.ResearchSshClientIo client,
  ServerSocket server, {
  io.HostKeyTrustHandler? onHostKeyTrust,
  Duration connectTimeout = const Duration(seconds: 5),
}) => client.connect(
  profile: _profile(server),
  password: 'pw',
  privateKeyPem: null,
  passphrase: null,
  onHostKeyTrust: onHostKeyTrust ?? (io.ResearchHostKeyInfo _) async => true,
  onHostKeyMismatch: (_, _) async => false,
  connectTimeout: connectTimeout,
);

void main() {
  group('post-rollback SSH lifecycle', () {
    test('a real TCP peer with no SSH handshake times out', () async {
      final accepted = <Socket>[];
      final server = await _silentListener(accepted: accepted);
      final client = io.ResearchSshClientIo();
      var hostKeyPrompted = false;
      addTearDown(() async {
        await client.disconnect();
        for (final socket in accepted) {
          await socket.close();
        }
        await server.close();
      });

      final clock = Stopwatch()..start();
      await expectLater(
        client
            .connect(
              profile: _profile(server),
              password: 'pw',
              privateKeyPem: null,
              passphrase: null,
              onHostKeyTrust: (_) async {
                hostKeyPrompted = true;
                return true;
              },
              onHostKeyMismatch: (_, _) async => false,
              connectTimeout: const Duration(milliseconds: 150),
            )
            .timeout(const Duration(seconds: 3)),
        throwsA(
          isA<ResearchSshException>().having(
            (e) => e.message,
            'message',
            'SSH 握手超时',
          ),
        ),
      );
      expect(accepted, isNotEmpty, reason: 'the TCP leg must really connect');
      expect(hostKeyPrompted, isFalse);
      expect(clock.elapsed, lessThan(const Duration(seconds: 3)));
      expect(client.isConnected, isFalse);
    });

    test('disconnect during pre-host-key handshake closes transport', () async {
      final server = await _silentListener();
      addTearDown(server.close);
      final harness = _newIoWithFake();
      final connecting = _startConnect(harness.client, server);
      final expectation = expectLater(
        connecting.timeout(const Duration(seconds: 1)),
        throwsA(
          isA<ResearchSshException>().having(
            (e) => e.message,
            'message',
            '连接已取消',
          ),
        ),
      );
      await harness.created;

      await harness.client.disconnect();
      await expectation;
      expect(harness.fake.closed, isTrue);
      expect(harness.client.isConnected, isFalse);
    });

    test('disconnect while host-key dialog is open cancels promptly', () async {
      final server = await _silentListener();
      addTearDown(server.close);
      final harness = _newIoWithFake();
      final trustGate = Completer<bool>();
      final trustStarted = Completer<void>();
      final connecting = _startConnect(
        harness.client,
        server,
        onHostKeyTrust: (_) {
          if (!trustStarted.isCompleted) trustStarted.complete();
          return trustGate.future;
        },
      );
      final expectation = expectLater(
        connecting.timeout(const Duration(seconds: 1)),
        throwsA(
          isA<ResearchSshException>().having(
            (e) => e.message,
            'message',
            '连接已取消',
          ),
        ),
      );
      await harness.created;
      final verification = harness.fake.verifyHostKey!(
        'ssh-ed25519',
        utf8.encode('SHA256:post-rollback'),
      );
      await trustStarted.future;

      await harness.client.disconnect();
      await expectation;
      expect(harness.fake.closed, isTrue);
      trustGate.complete(true);
      expect(
        await verification,
        isFalse,
        reason: 'a cancelled key is not trusted',
      );
      expect(harness.client.isConnected, isFalse);
    });

    test('exec requires an acknowledged zero exit status', () async {
      final server = await _silentListener();
      addTearDown(server.close);
      final harness = _newIoWithFake();
      harness.fake.shellFuture = Future.value(_FakeShellSession());
      final connecting = _startConnect(harness.client, server);
      await harness.created;
      await harness.fake.verifyHostKey!(
        'ssh-ed25519',
        utf8.encode('SHA256:post-rollback'),
      );
      harness.fake.authCompleter.complete();
      await connecting;
      expect(harness.client.interactiveTty, '/dev/pts/7');

      harness.fake.shellFuture = Future.value(_FakeExecSession(0));
      expect(await harness.client.runExec('known success'), 'ok');

      harness.fake.shellFuture = Future.value(_FakeExecSession(null));
      await expectLater(
        harness.client.runExec('unknown outcome'),
        throwsA(
          isA<ResearchSshExecException>()
              .having((e) => e.exitCode, 'exitCode', isNull)
              .having((e) => e.message, 'message', contains('未知')),
        ),
      );
      await harness.client.disconnect();
    });
  });

  test('tmux attach reports a disconnected shell write', () {
    const tmux = TmuxService();
    expect(
      () => tmux.attachInShell(_RejectedWriteClient(), 'train'),
      throwsA(
        isA<ResearchSshException>().having(
          (e) => e.message,
          'message',
          contains('已断开'),
        ),
      ),
    );
  });
}
