// Runs a Flutter app on a USB phone, hot reloads it whenever the code changes,
// and shows the phone's screen at http://localhost:4321.
// Usage: dart live/phone.dart [app folder]
//
// Claude works through <app>/.live/ :
//   status.json  what is happening now
//   log.txt      the app's log and errors
//   screen.png   the phone's screen after the last change or command
//   do.txt       Claude writes commands here, one per line (see runCommand)
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

const port = 4321;
const serverVersion = '3.3.4';

late final String here = File.fromUri(Platform.script).parent.path;
late final Directory app;
late final Directory live;
late final String adb;

final viewers = <WebSocket>{};
final log = <String>[];
Map<String, Object?> status = {};

String phone = '';
Process? flutter;
String? appId;
int requestId = 0;
final replies = <int, Completer<Map<String, dynamic>>>{};
bool needsFullRun = false;

Socket? control;
Uint8List? videoConfig;

Future<void> main(List<String> args) async {
  app = Directory(args.isEmpty ? '$here/../demo_app' : args.first).absolute;
  if (!File('${app.path}/pubspec.yaml').existsSync()) {
    stderr.writeln('There is no Flutter app in ${app.path}');
    exit(2);
  }
  live = Directory('${app.path}/.live')..createSync();
  File('${live.path}/.gitignore').writeAsStringSync('*\n');
  File('${live.path}/do.txt').writeAsStringSync('');
  adb = findAdb();

  await serve();
  unawaited(watchCode());
  unawaited(watchCommands());
  unawaited(mirror());
  ProcessSignal.sigint.watch().listen((_) => quit());

  while (true) {
    phone = await waitForPhone();
    await runApp();
  }
}

Future<void> quit() async {
  await stopFlutter();
  exit(0);
}

// ---------------------------------------------------------------- reporting

/// state: waiting | building | ready | error
void say(String state, String text) {
  status = {'state': state, 'text': text, 'at': DateTime.now().millisecondsSinceEpoch, 'phone': phone};
  stdout.writeln('[$state] $text');
  File('${live.path}/status.json').writeAsStringSync(jsonEncode(status));
  tellViewers({'status': status});
}

void note(String line) {
  // Android's own chatter hides what matters. Keep the app's lines and errors.
  if (RegExp(r'^[VDIW]/(?!flutter)').hasMatch(line)) return;
  log.add(line);
  if (log.length > 500) log.removeRange(0, log.length - 500);
  File('${live.path}/log.txt').writeAsStringSync(log.join('\n'));
  tellViewers({'log': line});
}

void tellViewers(Object message) {
  final text = jsonEncode(message);
  for (final v in viewers) {
    v.add(text);
  }
}

// -------------------------------------------------------------------- phone

String findAdb() {
  final exe = Platform.isWindows ? 'adb.exe' : 'adb';
  final env = Platform.environment;
  for (final sdk in [
    env['ANDROID_HOME'],
    env['ANDROID_SDK_ROOT'],
    if (env['LOCALAPPDATA'] != null) '${env['LOCALAPPDATA']}/Android/Sdk',
    if (env['HOME'] != null) ...['${env['HOME']}/Android/Sdk', '${env['HOME']}/Library/Android/sdk'],
  ]) {
    final path = '$sdk/platform-tools/$exe';
    if (sdk != null && File(path).existsSync()) return path;
  }
  final found = Process.runSync(Platform.isWindows ? 'where' : 'which', [exe]);
  if (found.exitCode == 0) return LineSplitter.split('${found.stdout}').first.trim();
  stderr.writeln('Android tools are missing on this computer. Install Android Studio, open it once, then try again.');
  exit(3);
}

Future<ProcessResult> adbRun(List<String> args, {bool binary = false}) =>
    Process.run(adb, ['-s', phone, ...args], stdoutEncoding: binary ? null : systemEncoding);

Future<String> waitForPhone() async {
  var said = '';
  while (true) {
    final out = (await Process.run(adb, ['devices'])).stdout as String;
    final rows = [
      for (final line in LineSplitter.split(out).skip(1))
        if (line.contains('\t')) line.split('\t'),
    ];
    for (final row in rows) {
      if (row[1].trim() != 'device') continue;
      final boot = await Process.run(adb, ['-s', row[0], 'shell', 'getprop', 'sys.boot_completed']);
      if ('${boot.stdout}'.trim() == '1') return row[0];
    }
    final text = rows.any((r) => r[1].trim() == 'unauthorized')
        ? 'Look at your phone and tap "Allow" on the USB debugging question'
        : rows.any((r) => r[1].trim() == 'device')
        ? 'The phone is still starting up'
        : 'Connect your phone with the USB cable and turn on USB debugging';
    if (text != said) say('waiting', said = text);
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}

// ------------------------------------------------------------------ flutter

Future<void> runApp() async {
  say('building', 'Installing the app on the phone. The first time takes a few minutes');
  needsFullRun = false;
  appId = null;
  final process = flutter = await Process.start(
    'flutter', ['run', '--machine', '-d', phone],
    workingDirectory: app.path, runInShell: Platform.isWindows,
  );
  final errors = process.stderr.transform(utf8.decoder).transform(const LineSplitter()).forEach(note);
  await for (final line in process.stdout.transform(utf8.decoder).transform(const LineSplitter())) {
    onFlutter(line);
  }
  await errors;
  await process.exitCode;
  for (final r in replies.values) {
    r.complete({'code': 1, 'message': 'The app stopped'});
  }
  replies.clear();
  final ran = appId != null;
  appId = null;
  if (needsFullRun) return;

  final connected = (await adbRun(['get-state'])).exitCode == 0;
  if (!connected) return;
  say('error', ran ? 'The app closed. Save a change to start it again' : 'The app could not be built. See the messages');
  while (!needsFullRun && (await adbRun(['get-state'])).exitCode == 0) {
    await Future<void>.delayed(const Duration(seconds: 1));
  }
}

/// On Windows flutter runs inside a shell, so its whole family must be ended.
Future<void> stopFlutter() async {
  final process = flutter;
  if (process == null) return;
  if (Platform.isWindows) {
    await Process.run('taskkill', ['/pid', '${process.pid}', '/t', '/f']);
  } else {
    process.kill();
  }
}

void onFlutter(String line) {
  if (!line.startsWith('[{')) return note(line);
  final Map<String, dynamic> message;
  try {
    message = (jsonDecode(line) as List).first as Map<String, dynamic>;
  } on FormatException {
    return note(line);
  }
  if (message['id'] case final int id) {
    final result = message['result'];
    replies.remove(id)?.complete(result is Map<String, dynamic>
        ? result
        : {'code': message['error'] == null ? 0 : 1, 'message': '${message['error']}'});
    return;
  }
  final params = message['params'] as Map<String, dynamic>? ?? {};
  switch (message['event']) {
    case 'app.started':
      appId = params['appId'] as String;
      say('ready', 'The app is live on the phone');
      if (needsFullRun) {
        needsFullRun = false; // the code changed during the build
        unawaited(reload());
      } else {
        unawaited(saveScreen());
      }
    case 'app.log':
      note('${params['log']}');
    case 'app.progress' when params['message'] != null && params['finished'] != true:
      note('${params['message']}');
    case 'daemon.logMessage' when params['level'] != 'status':
      note('${params['message']}');
  }
}

/// Hot reload keeps the app where it is. A full restart starts it from the top.
Future<void> reload({bool full = false}) async {
  final id = appId;
  if (id == null) {
    needsFullRun = true; // build failed or the app closed: try again
    return;
  }
  final clock = Stopwatch()..start();
  say('building', full ? 'Restarting the app' : 'Updating the app');
  final request = ++requestId;
  final reply = replies[request] = Completer();
  flutter!.stdin.writeln(jsonEncode([
    {'id': request, 'method': 'app.restart', 'params': {'appId': id, 'fullRestart': full, 'pause': false}},
  ]));
  final result = await reply.future;
  if (result['code'] == 0) {
    final seconds = (clock.elapsedMilliseconds / 1000).toStringAsFixed(1);
    say('ready', '${full ? 'Restarted' : 'Updated'} in $seconds seconds');
  } else {
    note('${result['message']}');
    say('error', 'The last change has a mistake. The phone still shows the version before it');
  }
  await Future<void>.delayed(const Duration(milliseconds: 600)); // let the screen draw
  await saveScreen();
}

// ------------------------------------------------------ code and commands

/// Looks at file times instead of system notices, because changes that Claude
/// makes through a shared folder do not always send one.
Future<void> watchCode() async {
  Map<String, DateTime> scan() => {
        for (final name in ['lib', 'assets'])
          if (Directory('${app.path}/$name').existsSync())
            for (final f in Directory('${app.path}/$name').listSync(recursive: true))
              if (f is File) f.path: f.statSync().modified,
        'pubspec.yaml': File('${app.path}/pubspec.yaml').statSync().modified,
      };
  bool same(Map<String, DateTime> a, Map<String, DateTime> b) =>
      a.length == b.length && a.keys.every((k) => a[k] == b[k]);

  var before = scan();
  while (true) {
    await Future<void>.delayed(const Duration(milliseconds: 300));
    try {
      var now = scan();
      if (same(before, now)) continue;
      while (true) {
        // Several files may be changing: wait until they settle.
        await Future<void>.delayed(const Duration(milliseconds: 200));
        final next = scan();
        if (same(now, next)) break;
        now = next;
      }
      final packages = before['pubspec.yaml'] != now['pubspec.yaml'];
      before = now;
      if (packages) {
        needsFullRun = true;
        await stopFlutter();
      } else {
        await reload();
      }
    } on FileSystemException {
      continue; // a file vanished while being read
    }
  }
}

Future<void> watchCommands() async {
  final file = File('${live.path}/do.txt');
  while (true) {
    await Future<void>.delayed(const Duration(milliseconds: 200));
    try {
      if (file.lengthSync() == 0) continue;
      final lines = file.readAsLinesSync();
      file.writeAsStringSync('');
      for (final line in lines.where((l) => l.trim().isNotEmpty)) {
        note('> $line');
        await runCommand(line.trim().split(' '));
      }
      await Future<void>.delayed(const Duration(milliseconds: 600));
      await saveScreen();
    } on Exception catch (e) {
      note('Command failed: $e');
    }
  }
}

/// tap x y | swipe x1 y1 x2 y2 | text words | back | home | shot | reload | restart
/// x and y are pixels in screen.png.
Future<void> runCommand(List<String> words) async {
  final rest = words.skip(1).toList();
  List<String> numbers(int n) {
    if (rest.length != n) throw FormatException('${words.first} needs $n numbers');
    return [for (final w in rest) '${int.parse(w)}'];
  }

  Future<void> input(List<String> args) => adbRun(['shell', 'input', ...args]);
  switch (words.first) {
    case 'tap':
      await input(['tap', ...numbers(2)]);
    case 'swipe':
      await input(['swipe', ...numbers(4), '300']);
    case 'text':
      final words = rest.join('%s');
      if (RegExp(r"[^\x20-\x7e]|'").hasMatch(words)) {
        throw const FormatException('text takes plain English letters, numbers and signs, without quotes');
      }
      await input(['text', "'$words'"]);
    case 'back':
      await input(['keyevent', '4']);
    case 'home':
      await input(['keyevent', '3']);
    case 'reload':
      await reload();
    case 'restart':
      await reload(full: true);
    case 'shot':
      break; // a picture is saved after every command
    default:
      throw FormatException('Unknown command ${words.first}');
  }
}

Future<void> saveScreen() async {
  final png = (await adbRun(['exec-out', 'screencap', '-p'], binary: true)).stdout as List<int>;
  if (png.isNotEmpty) File('${live.path}/screen.png').writeAsBytesSync(png);
}

// ------------------------------------------------------------------- screen

/// Streams the screen with scrcpy's server, which needs nothing installed on
/// the phone. Runs only while someone has the page open.
Future<void> mirror() async {
  const jar = '/data/local/tmp/live-screen.jar';
  while (true) {
    await Future<void>.delayed(const Duration(milliseconds: 500));
    if (viewers.isEmpty || phone.isEmpty || (await adbRun(['get-state'])).exitCode != 0) continue;
    Process? server;
    final sockets = <Socket>[];
    try {
      final pushed = await adbRun(['push', '$here/scrcpy-server-v$serverVersion', jar]);
      if (pushed.exitCode != 0) throw Exception(pushed.stderr);
      final id = Random().nextInt(0x7fffffff).toRadixString(16).padLeft(8, '0');
      final local = (await adbRun(['forward', 'tcp:0', 'localabstract:scrcpy_$id'])).stdout as String;
      server = await Process.start(adb, [
        '-s', phone, 'shell', 'CLASSPATH=$jar', 'app_process', '/',
        'com.genymobile.scrcpy.Server', serverVersion, 'scid=$id', 'tunnel_forward=true',
        'audio=false', 'max_size=1280', 'max_fps=60', 'video_bit_rate=6000000',
        'stay_awake=true', 'send_device_meta=false', 'send_codec_meta=false',
      ]);
      unawaited(server.stdout.transform(utf8.decoder).transform(const LineSplitter())
          .where((l) => l.contains('ERROR')).forEach((l) => note('Screen: $l')));
      unawaited(server.stderr.drain<void>());

      final (video, bytes) = await connectScreen(int.parse(local.trim()));
      sockets.add(video);
      final input = await Socket.connect('127.0.0.1', int.parse(local.trim()));
      input.setOption(SocketOption.tcpNoDelay, true);
      input.listen((_) {}, onError: (_) {});
      sockets.add(control = input);
      await readVideo(bytes);
    } on Exception catch (e) {
      note('Screen view restarting: $e');
    } finally {
      control = null;
      videoConfig = null;
      for (final s in sockets) {
        s.destroy();
      }
      server?.kill();
    }
  }
}

/// The first byte tells that the phone side is ready; adb accepts and then
/// drops connections until it is.
Future<(Socket, StreamIterator<Uint8List>)> connectScreen(int tcpPort) async {
  for (var i = 0; i < 150; i++) {
    final socket = await Socket.connect('127.0.0.1', tcpPort);
    final bytes = StreamIterator(socket);
    try {
      if (await bytes.moveNext()) return (socket, bytes);
    } on SocketException {
      // not ready yet
    }
    socket.destroy();
    await Future<void>.delayed(const Duration(milliseconds: 200));
  }
  throw const SocketException('the phone did not start sending its screen');
}

/// Each packet: 8 bytes of time and flags, 4 bytes of size, then the data.
Future<void> readVideo(StreamIterator<Uint8List> bytes) async {
  var buffer = Uint8List.sublistView(bytes.current, 1);
  while (true) {
    while (buffer.length >= 12) {
      final head = ByteData.sublistView(buffer);
      final end = 12 + head.getUint32(8);
      if (buffer.length < end) break;
      final flags = head.getUint8(0);
      final data = Uint8List.sublistView(buffer, 12, end);
      if (flags & 0x80 != 0) {
        videoConfig = Uint8List.fromList(data);
      } else {
        final key = flags & 0x40 != 0;
        final frame = BytesBuilder(copy: false)..addByte(key ? 1 : 0);
        if (key && videoConfig != null) frame.add(videoConfig!);
        frame.add(data);
        final packet = frame.takeBytes();
        for (final v in viewers) {
          v.add(packet);
        }
      }
      buffer = Uint8List.sublistView(buffer, end);
    }
    if (viewers.isEmpty || !await bytes.moveNext()) return;
    buffer = (BytesBuilder()..add(buffer)..add(bytes.current)).takeBytes();
  }
}

void sendControl(List<int> message) => control?.add(message);

// ---------------------------------------------------------------- web page

Future<void> serve() async {
  final HttpServer server;
  try {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, port);
  } on SocketException {
    stderr.writeln('The live phone is already running in another window. Close that one first.');
    exit(4);
  }
  const hosts = {'localhost:$port', '127.0.0.1:$port'};
  server.listen((request) async {
    // Other websites open in the browser must not reach the phone.
    final origin = request.headers.value('origin');
    final allowed = hosts.contains(request.headers.value('host')) &&
        (origin == null || hosts.contains(Uri.tryParse(origin)?.authority));
    final response = request.response;
    if (!allowed) {
      response.statusCode = HttpStatus.forbidden;
      await response.close();
    } else if (request.uri.path == '/ws' && origin != null) {
      addViewer(await WebSocketTransformer.upgrade(request));
    } else if (request.uri.path == '/') {
      response.headers.contentType = ContentType.html;
      response.headers.set('x-frame-options', 'DENY');
      await response.addStream(File('$here/phone.html').openRead());
      await response.close();
    } else {
      response.statusCode = HttpStatus.notFound;
      await response.close();
    }
  });
  stdout.writeln('Live phone page: http://localhost:$port');
}

void addViewer(WebSocket viewer) {
  viewers.add(viewer);
  viewer.add(jsonEncode({'status': status}));
  for (final line in log.skip(max(0, log.length - 50))) {
    viewer.add(jsonEncode({'log': line}));
  }
  sendControl([17]); // ask the phone for a complete picture to start from
  viewer.listen(
    (message) {
      if (message is List<int>) return sendControl(message);
      if (message == 'reload') unawaited(reload());
      if (message == 'restart') unawaited(reload(full: true));
    },
    onDone: () => viewers.remove(viewer),
    onError: (_) => viewers.remove(viewer),
  );
}
