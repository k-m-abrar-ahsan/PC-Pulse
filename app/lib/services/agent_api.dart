import 'dart:async';
import 'dart:convert';
import 'dart:io';

import '../models/snapshot.dart';

enum ProbeOutcome { ok, wrongPin, versionMismatch, notFound }

class ProbeResult {
  const ProbeResult(this.outcome, {this.info, this.agentVersion, this.message});

  final ProbeOutcome outcome;
  final AgentInfo? info;

  /// The agent's data-contract version, for a mismatch message.
  final int? agentVersion;
  final String? message;

  bool get ok => outcome == ProbeOutcome.ok;
}

/// One-off HTTP checks used while pairing, so errors are specific: agent not found,
/// wrong PIN, or a version mismatch.
class AgentApi {
  AgentApi({this.timeout = const Duration(seconds: 4)});

  final Duration timeout;

  Future<ProbeResult> probe(String host, int port, String pin) async {
    final client = HttpClient()..connectionTimeout = timeout;
    try {
      final health = await _getJson(client, Uri(scheme: 'http', host: host, port: port, path: '/api/health'));
      if (health.$1 != 200 || health.$2 is! Map || (health.$2 as Map)['ok'] != true) {
        return const ProbeResult(ProbeOutcome.notFound, message: 'No PC Pulse agent answered');
      }
      final v = ((health.$2 as Map)['v'] as num?)?.toInt();
      if (v != kSchemaVersion) {
        return ProbeResult(ProbeOutcome.versionMismatch, agentVersion: v);
      }
      final info = await _getJson(
        client,
        Uri(
          scheme: 'http',
          host: host,
          port: port,
          path: '/api/info',
          queryParameters: pin.isEmpty ? null : {'token': pin},
        ),
      );
      if (info.$1 == 401) return const ProbeResult(ProbeOutcome.wrongPin);
      if (info.$1 != 200 || info.$2 is! Map) {
        return ProbeResult(ProbeOutcome.notFound, message: 'Agent error (HTTP ${info.$1})');
      }
      return ProbeResult(
        ProbeOutcome.ok,
        info: AgentInfo.fromJson((info.$2 as Map).cast<String, dynamic>()),
      );
    } on SocketException catch (e) {
      return ProbeResult(ProbeOutcome.notFound, message: e.osError?.message ?? e.message);
    } on TimeoutException catch (_) {
      return const ProbeResult(ProbeOutcome.notFound, message: 'Timed out');
    } on HttpException catch (e) {
      return ProbeResult(ProbeOutcome.notFound, message: e.message);
    } on FormatException catch (_) {
      return const ProbeResult(ProbeOutcome.notFound, message: 'Not a PC Pulse agent');
    } finally {
      client.close(force: true);
    }
  }

  Future<(int, Object?)> _getJson(HttpClient client, Uri uri) async {
    final req = await client.getUrl(uri).timeout(timeout);
    final resp = await req.close().timeout(timeout);
    final body = await resp.transform(utf8.decoder).join().timeout(timeout);
    return (resp.statusCode, body.isEmpty ? null : jsonDecode(body));
  }
}
