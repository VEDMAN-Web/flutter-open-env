// Builds a Flutter app for the phone preview inside a Claude chat.
// Usage: dart live/preview.dart [app folder]
// Result: <app>/build/live/ - publish those files as an artifact.
import 'dart:convert';
import 'dart:io';

const fontHost = 'https://fonts.gstatic.com/s/';
// Emoji, Hindi, Gujarati and symbols. Flutter normally downloads these while
// the app runs, but a chat page may not load from other sites.
final fontPaths = RegExp(
    r'noto(?:sans|coloremoji|sansdevanagari|sansgujarati|sanssymbols)/v\d+/[\w.-]+\.woff2');

Future<void> main(List<String> args) async {
  final app = Directory(args.isEmpty ? 'demo_app' : args.first);
  if (!File('${app.path}/pubspec.yaml').existsSync()) {
    stderr.writeln('No Flutter app in ${app.path}');
    exit(2);
  }
  final clock = Stopwatch()..start();
  final build = await Process.run(
    'flutter',
    ['build', 'web', '--release', '-O1', '--no-tree-shake-icons',
      '--no-web-resources-cdn', '--no-wasm-dry-run'],
    workingDirectory: app.path,
    runInShell: Platform.isWindows,
  );
  if (build.exitCode != 0) {
    stderr.writeln('${build.stdout}\n${build.stderr}');
    exit(1);
  }

  final web = '${app.path}/build/web';
  final out = Directory('${app.path}/build/live');
  if (out.existsSync()) out.deleteSync(recursive: true);

  for (final f in Directory(web).listSync(recursive: true).whereType<File>()) {
    final path = f.path.substring(web.length + 1).replaceAll(r'\', '/');
    if (!needed(path)) continue;
    final to = File('${out.path}/app/$path')..parent.createSync(recursive: true);
    f.copySync(to.path);
  }

  final buildConfig = RegExp(r'_flutter\.buildConfig = .*?;\n', dotAll: true)
      .firstMatch(File('$web/flutter_bootstrap.js').readAsStringSync())!
      .group(0)!;
  File('${out.path}/app/index.html').writeAsStringSync('''
<!DOCTYPE html>
<html><head><meta charset="utf-8"><title>App</title>
<meta name="viewport" content="width=device-width,initial-scale=1">
<style>html,body{margin:0;height:100%;background:#fff}</style></head><body>
<script>
const tell = (type, text) => parent.postMessage({live: type, text}, '*');
addEventListener('error', e => tell('error', e.message));
addEventListener('unhandledrejection', e => tell('error', String(e.reason)));
const print = console.error;
console.error = (...a) => { print(...a); tell('error', a.join(' ')); };
</script>
<script src="flutter.js"></script>
<script>
${buildConfig}const config = {canvasKitBaseUrl: 'canvaskit/', canvasKitVariant: 'full', fontFallbackBaseUrl: 'gfonts/'};
_flutter.loader.load({
  config,
  onEntrypointLoaded: async loader => {
    const runner = await (await loader.initializeEngine(config)).runApp();
    tell('ready', '');
    return runner;
  },
});
</script></body></html>
''');

  await addFonts(File('$web/main.dart.js').readAsStringSync(), out);
  File('${File.fromUri(Platform.script).parent.path}/preview.html')
      .copySync('${out.path}/index.html');

  final files = out.listSync(recursive: true).whereType<File>().toList();
  final size = files.fold(0, (n, f) => n + f.lengthSync()) / 1e6;
  stdout.writeln(jsonEncode({
    'folder': out.absolute.path,
    'files': files.length,
    'megabytes': size.toStringAsFixed(1),
    'seconds': clock.elapsed.inSeconds,
  }));
}

/// Only what the preview loads; the rest are other renderers and debug data.
bool needed(String path) {
  if (path.startsWith('canvaskit/')) {
    return path == 'canvaskit/canvaskit.js' || path == 'canvaskit/canvaskit.wasm';
  }
  return path == 'main.dart.js' ||
      path == 'flutter.js' ||
      (path.startsWith('assets/') &&
          path != 'assets/NOTICES' &&
          path != 'assets/AssetManifest.bin');
}

Future<void> addFonts(String mainJs, Directory out) async {
  final cache = Directory('${Directory.systemTemp.path}/live-fonts');
  final http = HttpClient()..findProxy = HttpClient.findProxyFromEnvironment;
  for (final path in fontPaths.allMatches(mainJs).map((m) => m.group(0)!).toSet()) {
    final saved = File('${cache.path}/$path');
    if (!saved.existsSync()) {
      final res = await (await http.getUrl(Uri.parse('$fontHost$path'))).close();
      if (res.statusCode != 200) {
        stderr.writeln('Font skipped (${res.statusCode}): $path');
        await res.drain<void>();
        continue;
      }
      saved.parent.createSync(recursive: true);
      saved.writeAsBytesSync(await res.expand((b) => b).toList());
    }
    final to = File('${out.path}/app/gfonts/$path')..parent.createSync(recursive: true);
    saved.copySync(to.path);
  }
  http.close();
}
