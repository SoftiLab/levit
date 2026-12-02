import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

const _defaultUpstream = 'https://pub.dev';
const _pubV2ContentType = 'application/vnd.pub.v2+json';
const _publishedTimestamp = '2026-01-01T00:00:00.000Z';

/// Local Dart Hosted Pub Repository API v2 proxy for monorepo Pana checks.
///
/// Serves unpublished workspace packages under `packages/` as hosted tarballs
/// while forwarding all other package metadata requests to pub.dev.
///
/// Usage:
///   dart run scripts/local_pub_proxy.dart [--root=DIR] [--port=0]
///       [--port-file=FILE] [--upstream=URL]
Future<void> main(List<String> args) async {
  final rootPath = _parseArg(args, '--root') ?? Directory.current.path;
  final portArg = _parseArg(args, '--port');
  final port = portArg == null ? 0 : int.parse(portArg);
  final portFilePath = _parseArg(args, '--port-file');
  final upstream = Uri.parse(_parseArg(args, '--upstream') ?? _defaultUpstream);

  final proxy = await LocalPubProxy.start(
    rootDir: Directory(rootPath),
    port: port,
    upstream: upstream,
  );

  if (portFilePath != null) {
    final portFile = File(portFilePath);
    portFile.parent.createSync(recursive: true);
    final tempFile = File('$portFilePath.tmp');
    tempFile.writeAsStringSync('${proxy.port}\n');
    tempFile.renameSync(portFilePath);
  }

  stdout.writeln(
    'Local pub proxy listening on http://127.0.0.1:${proxy.port} '
    '(${proxy.packages.length} workspace packages)',
  );

  final shutdownCompleter = Completer<void>();
  StreamSubscription<ProcessSignal>? sigintSub;
  StreamSubscription<ProcessSignal>? sigtermSub;

  void triggerShutdown(ProcessSignal _) {
    if (!shutdownCompleter.isCompleted) {
      shutdownCompleter.complete();
    }
  }

  sigintSub = ProcessSignal.sigint.watch().listen(triggerShutdown);
  if (!Platform.isWindows) {
    sigtermSub = ProcessSignal.sigterm.watch().listen(triggerShutdown);
  }

  await shutdownCompleter.future;
  await sigintSub.cancel();
  await sigtermSub?.cancel();
  await proxy.close();
}

/// Packaged metadata and archive bytes for one workspace package.
class WorkspacePackageArchive {
  final String name;
  final String version;
  final Map<String, Object?> pubspec;
  final List<int> archiveBytes;
  final String archiveSha256;

  const WorkspacePackageArchive({
    required this.name,
    required this.version,
    required this.pubspec,
    required this.archiveBytes,
    required this.archiveSha256,
  });
}

/// Loopback HTTP server implementing Hosted Pub Repository API v2 for local
/// workspace packages with transparent fallback to an upstream pub host.
class LocalPubProxy {
  final HttpServer _server;
  final HttpClient _client;
  final Uri upstream;
  final Map<String, WorkspacePackageArchive> packages;

  LocalPubProxy._(this._server, this._client, this.upstream, this.packages);

  int get port => _server.port;

  /// Discovers publishable packages under `<rootDir>/packages`, archives each
  /// one, and starts listening on `127.0.0.1:<port>`.
  static Future<LocalPubProxy> start({
    required Directory rootDir,
    int port = 0,
    Uri? upstream,
  }) async {
    final packages = await loadWorkspaceArchives(rootDir);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
    final client = HttpClient();
    final proxy = LocalPubProxy._(
      server,
      client,
      upstream ?? Uri.parse(_defaultUpstream),
      packages,
    );
    unawaited(proxy._serveLoop());
    return proxy;
  }

  Future<void> close() async {
    await _server.close(force: true);
    _client.close(force: true);
  }

  Future<void> _serveLoop() async {
    await for (final request in _server) {
      unawaited(_handleRequest(request));
    }
  }

  Future<void> _handleRequest(HttpRequest request) async {
    try {
      final segments = request.uri.pathSegments;
      if (segments.length == 3 &&
          segments[0] == 'api' &&
          segments[1] == 'packages') {
        final local = packages[segments[2]];
        if (local != null) {
          _writePackageListing(request.response, local);
          return;
        }
      }

      if (segments.length == 4 &&
          segments[0] == 'api' &&
          segments[1] == 'packages' &&
          segments[3] == 'advisories') {
        if (packages.containsKey(segments[2])) {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.set(HttpHeaders.contentTypeHeader, _pubV2ContentType)
            ..write(
              jsonEncode({
                'advisories': const <Object>[],
                'advisoriesUpdated': _publishedTimestamp,
              }),
            );
          await request.response.close();
          return;
        }
      }

      if (segments.length == 4 &&
          segments[0] == 'packages' &&
          segments[2] == 'versions' &&
          segments[3].endsWith('.tar.gz')) {
        final local = packages[segments[1]];
        final expectedFile = local == null ? null : '${local.version}.tar.gz';
        if (local != null && segments[3] == expectedFile) {
          request.response
            ..statusCode = HttpStatus.ok
            ..headers.set(HttpHeaders.contentTypeHeader, 'application/gzip')
            ..add(local.archiveBytes);
          await request.response.close();
          return;
        }
      }

      await _proxyToUpstream(request);
    } catch (error) {
      try {
        request.response
          ..statusCode = HttpStatus.badGateway
          ..headers.contentType = ContentType.text
          ..write('Proxy error: $error');
        await request.response.close();
      } catch (_) {}
    }
  }

  void _writePackageListing(
    HttpResponse response,
    WorkspacePackageArchive archive,
  ) {
    final archiveUrl =
        'http://127.0.0.1:$port/packages/${archive.name}/versions/'
        '${archive.version}.tar.gz';
    final versionEntry = <String, Object?>{
      'version': archive.version,
      'archive_url': archiveUrl,
      'archive_sha256': archive.archiveSha256,
      'pubspec': archive.pubspec,
      'published': _publishedTimestamp,
    };
    response
      ..statusCode = HttpStatus.ok
      ..headers.set(HttpHeaders.contentTypeHeader, _pubV2ContentType)
      ..write(
        jsonEncode({
          'name': archive.name,
          'latest': versionEntry,
          'versions': [versionEntry],
        }),
      );
    unawaited(response.close());
  }

  Future<void> _proxyToUpstream(HttpRequest request) async {
    final targetUri = upstream.replace(
      path: request.uri.path,
      query: request.uri.hasQuery ? request.uri.query : null,
    );
    final upstreamReq = await _client.openUrl(request.method, targetUri);
    final accept = request.headers.value(HttpHeaders.acceptHeader);
    if (accept != null) {
      upstreamReq.headers.set(HttpHeaders.acceptHeader, accept);
    }
    final userAgent = request.headers.value(HttpHeaders.userAgentHeader);
    if (userAgent != null) {
      upstreamReq.headers.set(HttpHeaders.userAgentHeader, userAgent);
    }

    final upstreamResp = await upstreamReq.close();
    request.response.statusCode = upstreamResp.statusCode;
    final contentType = upstreamResp.headers.value(
      HttpHeaders.contentTypeHeader,
    );
    if (contentType != null) {
      request.response.headers.set(HttpHeaders.contentTypeHeader, contentType);
    }
    await upstreamResp.pipe(request.response);
  }
}

/// Discovers and packages all publishable workspace packages under
/// `<rootDir>/packages`.
Future<Map<String, WorkspacePackageArchive>> loadWorkspaceArchives(
  Directory rootDir,
) async {
  final packagesRoot = Directory(p.join(rootDir.path, 'packages'));
  if (!packagesRoot.existsSync()) return const {};

  final result = <String, WorkspacePackageArchive>{};
  final packageDirs = _discoverPublishablePackageDirs(packagesRoot);
  for (final dir in packageDirs) {
    final archive = await buildPackageArchive(dir);
    if (archive != null) {
      result[archive.name] = archive;
    }
  }
  return result;
}

List<Directory> _discoverPublishablePackageDirs(Directory packagesRoot) {
  final found = <Directory>[];
  void walk(Directory dir, int depth) {
    if (depth > 3) return;
    final pubspecFile = File(p.join(dir.path, 'pubspec.yaml'));
    if (pubspecFile.existsSync()) {
      found.add(dir);
      return;
    }
    for (final entity in dir.listSync(followLinks: false)) {
      if (entity is! Directory) continue;
      final name = p.basename(entity.path);
      if (name.startsWith('.') || name == 'build' || name == 'example') {
        continue;
      }
      walk(entity, depth + 1);
    }
  }

  walk(packagesRoot, 0);
  found.sort((a, b) => a.path.compareTo(b.path));
  return found;
}

/// Builds an in-memory `.tar.gz` archive and normalized pubspec map for [dir].
///
/// Returns `null` when the package sets `publish_to: none` or lacks a version.
Future<WorkspacePackageArchive?> buildPackageArchive(Directory dir) async {
  final pubspecFile = File(p.join(dir.path, 'pubspec.yaml'));
  if (!pubspecFile.existsSync()) return null;

  final parsed = _yamlToPlain(loadYaml(pubspecFile.readAsStringSync()));
  if (parsed is! Map<String, Object?>) return null;
  if (parsed['publish_to'] == 'none') return null;

  final name = parsed['name'];
  final version = parsed['version'];
  if (name is! String || version is! String) return null;

  final normalizedPubspec = Map<String, Object?>.of(parsed)
    ..remove('dependency_overrides')
    ..remove('workspace')
    ..remove('resolution');

  final relativeFiles = collectPackageFiles(dir);
  final tempDir = Directory.systemTemp.createTempSync('levit_pub_archive_');
  try {
    final fileList = File(p.join(tempDir.path, 'files.txt'))
      ..writeAsStringSync('${relativeFiles.join('\n')}\n');
    final archiveFile = File(p.join(tempDir.path, '$name-$version.tar.gz'));

    final tarResult = await Process.run(
      'tar',
      ['-czf', archiveFile.path, '-C', dir.path, '-T', fileList.path],
      environment: const {'COPYFILE_DISABLE': '1'},
    );
    if (tarResult.exitCode != 0) {
      throw ProcessException(
        'tar',
        ['-czf', archiveFile.path],
        '${tarResult.stdout}\n${tarResult.stderr}'.trim(),
        tarResult.exitCode,
      );
    }

    final bytes = archiveFile.readAsBytesSync();
    final sha256 = await computeFileSha256(archiveFile);
    return WorkspacePackageArchive(
      name: name,
      version: version,
      pubspec: normalizedPubspec,
      archiveBytes: bytes,
      archiveSha256: sha256,
    );
  } finally {
    tempDir.deleteSync(recursive: true);
  }
}

/// Collects POSIX-relative file paths inside [packageDir] suitable for a hosted
/// package archive, excluding monorepo overrides and build artifacts.
List<String> collectPackageFiles(Directory packageDir) {
  final files = <String>[];
  void walk(Directory current, List<String> prefix) {
    final entries = current.listSync(followLinks: false)
      ..sort((a, b) => a.path.compareTo(b.path));
    for (final entry in entries) {
      final name = p.basename(entry.path);
      final isRoot = prefix.isEmpty;
      if (entry is Directory) {
        if (name == '.dart_tool' ||
            name == '.git' ||
            (isRoot &&
                (name == 'build' ||
                    name == 'coverage' ||
                    name == 'levit_devtools_extension'))) {
          continue;
        }
        walk(entry, [...prefix, name]);
      } else if (entry is File) {
        if (name == 'pubspec_overrides.yaml' ||
            name == 'pubspec.lock' ||
            name == '.DS_Store' ||
            name.endsWith('.iml') ||
            name.startsWith('pana-') ||
            (isRoot && name == 'analysis_options.yaml')) {
          continue;
        }
        files.add([...prefix, name].join('/'));
      }
    }
  }

  walk(packageDir, const []);
  return files;
}

/// Computes the lowercase hexadecimal SHA-256 digest of [file] using standard
/// platform checksum utilities (`sha256sum` on Linux, `shasum -a 256` on macOS).
Future<String> computeFileSha256(File file) async {
  final candidates = <List<String>>[
    if (Platform.isMacOS)
      ['shasum', '-a', '256', file.path]
    else
      ['sha256sum', file.path],
    if (Platform.isMacOS)
      ['sha256sum', file.path]
    else
      ['shasum', '-a', '256', file.path],
  ];

  for (final cmd in candidates) {
    try {
      final result = await Process.run(cmd.first, cmd.sublist(1));
      if (result.exitCode == 0) {
        final token = (result.stdout as String).trim().split(RegExp(r'\s+'))[0];
        if (token.length == 64) return token.toLowerCase();
      }
    } on ProcessException {
      // Try next checksum binary.
    }
  }

  throw StateError('Unable to compute SHA-256 digest for ${file.path}.');
}

Object? _yamlToPlain(Object? value) {
  if (value is YamlMap) {
    return <String, Object?>{
      for (final entry in value.entries)
        entry.key.toString(): _yamlToPlain(entry.value),
    };
  }
  if (value is YamlList) {
    return value.map(_yamlToPlain).toList();
  }
  return value;
}

String? _parseArg(List<String> args, String key) {
  final prefix = '$key=';
  for (final arg in args) {
    if (arg.startsWith(prefix)) {
      final value = arg.substring(prefix.length).trim();
      return value.isEmpty ? null : value;
    }
  }
  return null;
}
