import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:flutter_scene/scene.dart'
    show AnimationClip, CuboidGeometry, Mesh, Node, PerspectiveCamera, PhysicallyBasedMaterial, Scene, SceneView;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:vector_math/vector_math.dart' as vm;

const bone = Color(0xFFE9E1D0);
const blood = Color(0xFFA3121B);
const night = Color(0xFF07080B);

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
  runApp(const MaterialApp(debugShowCheckedModeBanner: false, home: GamePage()));
}

/// Model 3D dibungkus node sendiri supaya transform bawaan file GLB tidak tertimpa.
class Actor {
  Actor(this.holder, this.clips);
  final Node holder;
  final Map<String, AnimationClip> clips;

  static Future<Actor> load(String file, double scale) async {
    final model = await Node.fromGlbAsset('assets/$file');
    final clips = <String, AnimationClip>{};
    for (final name in ['Idle', 'Walk', 'Run', 'Crawl', 'Attack']) {
      for (final n in [name, name.toLowerCase(), 'Armature|$name']) {
        final a = model.findAnimationByName(n);
        if (a != null) {
          clips[name] = model.createAnimationClip(a)
            ..loop = true
            ..weight = 0
            ..play();
          break;
        }
      }
    }
    final holder = Node()..add(model);
    holder.scale = vm.Vector3.all(scale);
    return Actor(holder, clips);
  }

  String _now = '';
  void play(String name) {
    if (_now == name || !clips.containsKey(name)) return;
    _now = name;
    clips.forEach((k, c) => c.weight = k == name ? 1 : 0);
  }
}

enum Kind { desk, beam, locker, walker, crawler }

class Obstacle {
  Obstacle(this.kind, this.node, this.lane);
  final Kind kind;
  final Node node;
  int lane;
  double z = 0;
  bool active = false, passed = false;
}

class Soul {
  Soul(this.node);
  final Node node;
  int lane = 0;
  double z = 0;
  bool active = false;
}

enum Phase { loading, error, lobby, run, pause, dead }

const stories = [
  (0, 'Bel Tengah Malam', 'Nara terbangun di perpustakaan sekolah. Jam menunjuk 00.00 dan bel berbunyi tiga belas kali.'),
  (400, 'Daftar Hadir', 'Di papan ada daftar murid yang hilang. Namanya sendiri tertulis di sana, tintanya masih basah.'),
  (1000, 'Ruang Piket', 'Satu aturan tertulis di pintu: kalau ada yang memanggil dari ujung lorong, jangan menoleh.'),
  (2000, 'Pintu Gerbang', 'Gerbang hanya terbuka untuk orang yang punya bayangan. Bayangan Nara tinggal separuh.'),
];

class GamePage extends StatefulWidget {
  const GamePage({super.key});
  @override
  State<GamePage> createState() => _GamePageState();
}

class _GamePageState extends State<GamePage> with SingleTickerProviderStateMixin {
  final scene = Scene();
  final rng = math.Random();
  final hud = ValueNotifier<int>(0);
  late final Ticker ticker;
  SharedPreferences? prefs;

  Phase phase = Phase.loading;
  String message = 'Membuka gerbang sekolah';
  late Actor hero, chaser;
  final segments = <Node>[];
  final obstacles = <Obstacle>[];
  final souls = <Soul>[];

  Duration last = Duration.zero;
  double dist = 0, speed = 8.5, y = 0, vy = 0, x = 0, slide = 0, near = 0, nextRow = 18, safe = 0, clock = 0;
  int lane = 0, got = 0, best = 0, wallet = 0;
  bool revived = false;
  double side = 1, facing = 0;
  Offset drag = Offset.zero;
  bool swiped = false;

  @override
  void initState() {
    super.initState();
    ticker = createTicker(tick);
    boot();
  }

  @override
  void dispose() {
    ticker.dispose();
    hud.dispose();
    super.dispose();
  }

  Node box(double w, double h, double d, Color c, double px, double py, double pz, {double glow = 0}) {
    final m = PhysicallyBasedMaterial()
      ..baseColorFactor = vm.Vector4(c.r, c.g, c.b, 1)
      ..emissiveFactor = vm.Vector4(c.r * glow, c.g * glow, c.b * glow, 1)
      ..metallicFactor = 0
      ..roughnessFactor = .85;
    final n = Node(mesh: Mesh(CuboidGeometry(vm.Vector3(w, h, d)), m));
    n.position = vm.Vector3(px, py, pz);
    return n;
  }

  Node corridor() {
    final s = Node();
    s.add(box(5.2, .1, 6, const Color(0xFF33291F), 0, -.05, 0));
    for (var i = -1; i <= 1; i++) {
      s.add(box(.03, .01, 6, const Color(0xFF17120D), i * 1.5 + .75, .006, 0));
    }
    for (final k in [-1.0, 1.0]) {
      s.add(box(.2, 3.6, 6, const Color(0xFF39433E), k * 2.6, 1.8, 0));
      s.add(box(.05, 1.0, 6, const Color(0xFF1E2A27), k * 2.47, .5, 0));
      s.add(box(.06, 1.2, 1.6, const Color(0xFF55708A), k * 2.47, 2.2, -1.6, glow: .35));
      s.add(box(.08, 1.2, .08, const Color(0xFF14100C), k * 2.43, 2.2, -1.6));
      s.add(box(.08, 2.3, 1.1, const Color(0xFF2B1B14), k * 2.46, 1.15, 1.4));
    }
    s.add(box(5.2, .2, .25, const Color(0xFF15120F), 0, 3.5, 2.6));
    return s;
  }

  Node furniture(Kind k) {
    final n = Node();
    const wood = Color(0xFF6A4526), iron = Color(0xFF2A2C30);
    if (k == Kind.desk) {
      n.add(box(1.2, .08, .7, wood, 0, .66, 0));
      for (final a in [-.52, .52]) {
        for (final b in [-.28, .28]) {
          n.add(box(.06, .62, .06, iron, a, .31, b));
        }
      }
      n.add(box(1.1, .25, .04, wood, 0, .45, .3));
    } else if (k == Kind.beam) {
      n.add(box(1.45, .28, .28, wood, 0, 1.45, 0));
      n.add(box(.06, 2.2, .06, iron, -.55, 2.6, 0));
      n.add(box(.06, 2.2, .06, iron, .55, 2.6, 0));
      n.add(box(.3, .5, .05, blood, .2, 1.2, 0));
    } else {
      n.add(box(1.25, 2.3, .7, const Color(0xFF3C5159), 0, 1.15, 0));
      for (final a in [-.31, .31]) {
        n.add(box(.56, 2.1, .03, const Color(0xFF4C646D), a, 1.15, -.36));
        n.add(box(.3, .04, .02, iron, a, 1.9, -.39));
        n.add(box(.3, .04, .02, iron, a, 1.78, -.39));
      }
    }
    return n;
  }

  Future<void> boot() async {
    try {
      prefs = await SharedPreferences.getInstance();
      best = prefs!.getInt('best') ?? 0;
      wallet = prefs!.getInt('souls') ?? 0;
      side = prefs!.getDouble('side') ?? 1;
      facing = prefs!.getDouble('facing') ?? 0;
      await Scene.initializeStaticResources();
      scene.exposure = .8;
      for (var i = 0; i < 9; i++) {
        final s = corridor();
        segments.add(s);
        scene.add(s);
      }
      progress('Memanggil murid');
      hero = await Actor.load('murid.glb', 1.5);
      scene.add(hero.holder);
      progress('Memanggil penghuni sekolah');
      chaser = await Actor.load('siswi.glb', 1.25);
      scene.add(chaser.holder);
      for (final spec in [(Kind.walker, 'siswi.glb', 1.0), (Kind.walker, 'guru.glb', 1.0), (Kind.crawler, 'rangkak.glb', 1.0), (Kind.crawler, 'rangkak.glb', 1.0)]) {
        final a = await Actor.load(spec.$2, spec.$3);
        a.play(spec.$1 == Kind.walker ? 'Walk' : 'Crawl');
        obstacles.add(Obstacle(spec.$1, a.holder, 0));
        scene.add(a.holder);
      }
      for (var i = 0; i < 12; i++) {
        final k = [Kind.desk, Kind.beam, Kind.locker][i % 3];
        final n = furniture(k);
        obstacles.add(Obstacle(k, n, 0));
        scene.add(n);
      }
      for (var i = 0; i < 30; i++) {
        final n = box(.18, .18, .18, const Color(0xFF9FF2E4), 0, 1, 0, glow: 1.6);
        souls.add(Soul(n));
        scene.add(n);
      }
      reset();
      phase = Phase.lobby;
      if (mounted) setState(() {});
      ticker.start();
    } catch (e) {
      phase = Phase.error;
      message = '$e';
      if (mounted) setState(() {});
    }
  }

  void progress(String s) {
    if (mounted) setState(() => message = s);
  }

  void reset() {
    dist = y = vy = x = slide = near = safe = 0;
    speed = 8.5;
    nextRow = 18;
    lane = got = 0;
    revived = false;
    for (final o in obstacles) {
      o.active = false;
      o.node.visible = false;
    }
    for (final s in souls) {
      s.active = false;
      s.node.visible = false;
    }
  }

  void go(Phase p) {
    if (p == Phase.run && phase != Phase.pause && phase != Phase.dead) reset();
    setState(() => phase = p);
  }

  void spawnRow() {
    final z = 34.0;
    final lanes = [-1, 0, 1]..shuffle(rng);
    final count = rng.nextDouble() < .35 ? 2 : 1;
    for (var i = 0; i < count; i++) {
      final free = obstacles.where((o) => !o.active).toList();
      if (free.isEmpty) break;
      final o = free[rng.nextInt(free.length)];
      o
        ..active = true
        ..passed = false
        ..lane = lanes[i]
        ..z = z;
    }
    final open = lanes.last;
    var placed = 0;
    for (final s in souls) {
      if (s.active) continue;
      s
        ..active = true
        ..lane = open
        ..z = z - 3 + placed * 1.3;
      if (++placed == 5) break;
    }
  }

  void hit() {
    if (safe > 0) return;
    if (near > 0) {
      die();
    } else {
      near = 7;
      safe = 1;
      HapticFeedback.heavyImpact();
    }
  }

  void die() {
    HapticFeedback.vibrate();
    final m = dist.floor();
    if (m > best) best = m;
    prefs?.setInt('best', best);
    prefs?.setInt('souls', wallet);
    chaser.play('Attack');
    setState(() => phase = Phase.dead);
  }

  void revive() {
    wallet -= 250;
    prefs?.setInt('souls', wallet);
    revived = true;
    near = 0;
    safe = 2.5;
    for (final o in obstacles) {
      o.active = false;
      o.node.visible = false;
    }
    go(Phase.run);
  }

  void tick(Duration now) {
    final dt = ((now - last).inMicroseconds / 1e6).clamp(0.0, .05).toDouble();
    last = now;
    if (phase == Phase.pause) return;
    clock += dt;
    if (phase == Phase.run) step(dt);
    place();
    hud.value++;
  }

  void step(double dt) {
    speed = math.min(19, speed + .12 * dt);
    final move = speed * dt;
    dist += move;
    x += (lane * 1.5 - x) * math.min(1, dt * 14);
    vy -= 20 * dt;
    y += vy * dt;
    if (y < 0) {
      y = 0;
      vy = 0;
    }
    slide = math.max(0, slide - dt);
    near = math.max(0, near - dt);
    safe = math.max(0, safe - dt);
    nextRow -= move;
    if (nextRow <= 0) {
      spawnRow();
      nextRow = 9 + rng.nextDouble() * 4 + speed * .25;
    }
    for (final o in obstacles) {
      if (!o.active) continue;
      o.z -= move;
      if (o.z < -5) o.active = false;
      if (!o.passed && o.z.abs() < .55 && (o.lane * 1.5 - x).abs() < .85) {
        final low = o.kind == Kind.desk || o.kind == Kind.crawler;
        final clear = (low && y > .65) || (o.kind == Kind.beam && slide > 0);
        if (!clear) {
          o.passed = true;
          hit();
        }
      }
    }
    for (final s in souls) {
      if (!s.active) continue;
      s.z -= move;
      if (s.z < -4) s.active = false;
      if (s.z.abs() < .7 && (s.lane * 1.5 - x).abs() < .8 && y < 1.4) {
        s.active = false;
        got++;
        wallet++;
      }
    }
  }

  vm.Quaternion yaw(double a) => vm.Quaternion.axisAngle(vm.Vector3(0, 1, 0), a);

  void place() {
    for (var i = 0; i < segments.length; i++) {
      var z = i * 6.0 - (dist % 6) - 6;
      segments[i].position = vm.Vector3(0, 0, z);
    }
    final running = phase == Phase.run;
    hero.play(running ? 'Run' : 'Idle');
    hero.holder.position = vm.Vector3(x * side, y, 0);
    var q = yaw(facing + (phase == Phase.lobby ? math.pi : 0));
    if (slide > 0) q = q * vm.Quaternion.axisAngle(vm.Vector3(1, 0, 0), -1.2);
    hero.holder.rotation = q;
    hero.holder.visible = safe <= 0 || (clock * 12).floor().isEven;

    chaser.holder.visible = phase == Phase.dead || (running && near > 0);
    if (chaser.holder.visible) {
      if (running) chaser.play('Run');
      final dead = phase == Phase.dead;
      chaser.holder.position = vm.Vector3(dead ? x * side : x * side + (x > 0 ? -1.1 : 1.1), 0, dead ? -1.0 : -1.5);
      chaser.holder.rotation = yaw(facing);
    }
    for (final o in obstacles) {
      o.node.visible = o.active;
      if (!o.active) continue;
      o.node.position = vm.Vector3(o.lane * 1.5 * side, 0, o.z);
      if (o.kind == Kind.walker || o.kind == Kind.crawler) o.node.rotation = yaw(facing + math.pi);
    }
    for (final s in souls) {
      s.node.visible = s.active;
      if (!s.active) continue;
      s.node.position = vm.Vector3(s.lane * 1.5 * side, .9 + math.sin(clock * 4 + s.z) * .12, s.z);
      s.node.rotation = yaw(clock * 2) * vm.Quaternion.axisAngle(vm.Vector3(1, 0, 1).normalized(), .8);
    }
  }

  PerspectiveCamera camera(Duration _) {
    if (phase == Phase.lobby) {
      return PerspectiveCamera(position: vm.Vector3(0, 1.5, -3.4), target: vm.Vector3(0, .95, 0));
    }
    return PerspectiveCamera(position: vm.Vector3(x * side * .5, 2.7, -4.3), target: vm.Vector3(x * side * .7, 1.0, 4));
  }

  void swipe(DragUpdateDetails d) {
    if (phase != Phase.run || swiped) return;
    drag += d.delta;
    if (drag.distance < 28) return;
    swiped = true;
    if (drag.dx.abs() > drag.dy.abs()) {
      lane = (lane + (drag.dx > 0 ? 1 : -1)).clamp(-1, 1);
    } else if (drag.dy < 0) {
      if (y == 0) {
        vy = 7.2;
        slide = 0;
      }
    } else {
      slide = .75;
      if (y > 0) vy = -10;
    }
  }

  @override
  Widget build(BuildContext context) {
    final ready = phase != Phase.loading && phase != Phase.error;
    return Scaffold(
      backgroundColor: night,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onPanStart: (_) {
          drag = Offset.zero;
          swiped = false;
        },
        onPanUpdate: swipe,
        child: Stack(fit: StackFit.expand, children: [
          if (ready) SceneView(scene, cameraBuilder: camera),
          const IgnorePointer(child: CustomPaint(painter: Vignette())),
          SafeArea(child: overlay()),
        ]),
      ),
    );
  }

  TextStyle type(double size, [Color c = bone]) =>
      TextStyle(fontFamily: 'serif', fontSize: size, color: c, height: 1.3, shadows: const [Shadow(blurRadius: 12, color: Colors.black)]);

  Widget overlay() {
    switch (phase) {
      case Phase.loading:
      case Phase.error:
        return Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(32),
            child: Text(phase == Phase.error ? 'Gagal membuka game. Foto layar ini:\n\n$message' : message,
                textAlign: TextAlign.center, style: type(16)),
          ),
        );
      case Phase.lobby:
        return Column(children: [
          const SizedBox(height: 28),
          Text('LORONG', style: type(46).copyWith(letterSpacing: 14, height: 1)),
          Text('ARWAH', style: type(64, blood).copyWith(letterSpacing: 8, fontStyle: FontStyle.italic, height: 1.05)),
          Text('Rekor $best m, $wallet arwah', style: type(14)),
          const Spacer(),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, crossAxisAlignment: CrossAxisAlignment.center, children: [
            Sigil(Glyph.book, 'Cerita', showStory),
            Sigil(Glyph.bell, 'Masuk', () => go(Phase.run), big: true),
            Sigil(Glyph.gear, 'Atur', showSettings),
          ]),
          const SizedBox(height: 14),
          Text('Model: vinish.dev, CC BY 4.0', style: type(10, Colors.white54)),
          const SizedBox(height: 8),
        ]);
      case Phase.run:
        return ValueListenableBuilder(
          valueListenable: hud,
          builder: (_, __, ___) => Padding(
            padding: const EdgeInsets.all(18),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('${dist.floor()} m', style: type(30)),
                Text('$got arwah', style: type(15, const Color(0xFF9FF2E4))),
                if (near > 0) Text('Dia di belakangmu', style: type(18, const Color(0xFFFF4A4A))),
              ]),
              const Spacer(),
              IconButton(onPressed: () => go(Phase.pause), icon: const Icon(Icons.pause, color: bone, size: 30)),
            ]),
          ),
        );
      case Phase.pause:
        return Center(
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            Sigil(Glyph.door, 'Lobi', () => go(Phase.lobby)),
            Sigil(Glyph.bell, 'Lanjut', () => go(Phase.run), big: true),
          ]),
        );
      case Phase.dead:
        return Column(mainAxisAlignment: MainAxisAlignment.end, children: [
          Text('Tertangkap', style: type(44, blood).copyWith(fontStyle: FontStyle.italic)),
          Text('${dist.floor()} m, $got arwah', style: type(16)),
          const SizedBox(height: 18),
          Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
            Sigil(Glyph.door, 'Lobi', () {
              reset();
              go(Phase.lobby);
            }),
            if (!revived && wallet >= 250) Sigil(Glyph.charm, 'Jimat 250', revive, big: true),
            Sigil(Glyph.bell, 'Ulang', () {
              reset();
              setState(() => phase = Phase.run);
            }),
          ]),
          const SizedBox(height: 28),
        ]);
    }
  }

  void showStory() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF111013),
      isScrollControlled: true,
      builder: (_) => ListView(shrinkWrap: true, padding: const EdgeInsets.all(24), children: [
        for (final s in stories) ...[
          Text(best >= s.$1 ? s.$2 : 'Terkunci sampai ${s.$1} m', style: type(20, blood)),
          if (best >= s.$1) Text(s.$3, style: type(15)),
          const SizedBox(height: 18),
        ],
      ]),
    );
  }

  void showSettings() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF111013),
      builder: (sheet) => Column(mainAxisSize: MainAxisSize.min, children: [
        ListTile(
          title: Text('Balik kiri dan kanan', style: type(16)),
          subtitle: Text('Pakai kalau geser kiri malah jalan ke kanan', style: type(12, Colors.white60)),
          onTap: () {
            side = -side;
            prefs?.setDouble('side', side);
            Navigator.pop(sheet);
          },
        ),
        ListTile(
          title: Text('Balik arah badan', style: type(16)),
          subtitle: Text('Pakai kalau karakter larinya mundur', style: type(12, Colors.white60)),
          onTap: () {
            facing = facing == 0 ? math.pi : 0;
            prefs?.setDouble('facing', facing);
            Navigator.pop(sheet);
          },
        ),
        const SizedBox(height: 16),
      ]),
    );
  }
}

class Vignette extends CustomPainter {
  const Vignette();
  @override
  void paint(Canvas canvas, Size size) {
    final r = Offset.zero & size;
    canvas.drawRect(
      r,
      Paint()
        ..shader = const RadialGradient(radius: 1.05, colors: [Color(0x00000000), Color(0x55020305), Color(0xF0020305)], stops: [.35, .65, 1])
            .createShader(r),
    );
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}

enum Glyph { bell, book, gear, door, charm }

class Sigil extends StatelessWidget {
  const Sigil(this.glyph, this.label, this.onTap, {super.key, this.big = false});
  final Glyph glyph;
  final String label;
  final VoidCallback onTap;
  final bool big;

  @override
  Widget build(BuildContext context) {
    final s = big ? 108.0 : 70.0;
    return GestureDetector(
      onTap: onTap,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        CustomPaint(size: Size.square(s), painter: GlyphPainter(glyph, big)),
        Text(label, style: const TextStyle(fontFamily: 'serif', color: bone, fontSize: 14)),
      ]),
    );
  }
}

class GlyphPainter extends CustomPainter {
  GlyphPainter(this.glyph, this.big);
  final Glyph glyph;
  final bool big;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 100);
    final rng = math.Random(glyph.index + 3);
    final blot = Path();
    for (var i = 0; i <= 26; i++) {
      final a = i / 26 * math.pi * 2;
      final r = 38 + rng.nextDouble() * (i.isEven ? 11 : 3);
      final p = Offset(50 + math.cos(a) * r, 50 + math.sin(a) * r);
      i == 0 ? blot.moveTo(p.dx, p.dy) : blot.lineTo(p.dx, p.dy);
    }
    canvas.drawPath(blot..close(), Paint()..color = big ? blood : const Color(0xE6161419));
    final line = Paint()
      ..color = bone
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final p = Path();
    switch (glyph) {
      case Glyph.bell:
        p
          ..moveTo(30, 65)
          ..cubicTo(38, 58, 34, 30, 50, 30)
          ..cubicTo(66, 30, 62, 58, 70, 65)
          ..close()
          ..moveTo(50, 24)
          ..lineTo(50, 30)
          ..moveTo(44, 72)
          ..quadraticBezierTo(50, 78, 56, 72);
      case Glyph.book:
        p
          ..moveTo(50, 36)
          ..quadraticBezierTo(40, 28, 28, 32)
          ..lineTo(28, 66)
          ..quadraticBezierTo(40, 62, 50, 70)
          ..quadraticBezierTo(60, 62, 72, 66)
          ..lineTo(72, 32)
          ..quadraticBezierTo(60, 28, 50, 36)
          ..lineTo(50, 70);
      case Glyph.gear:
        p.addOval(Rect.fromCircle(center: const Offset(50, 50), radius: 10));
        for (var i = 0; i < 8; i++) {
          final a = i * math.pi / 4;
          p
            ..moveTo(50 + math.cos(a) * 17, 50 + math.sin(a) * 17)
            ..lineTo(50 + math.cos(a) * 25, 50 + math.sin(a) * 25);
        }
      case Glyph.door:
        p
          ..moveTo(34, 72)
          ..lineTo(34, 28)
          ..lineTo(64, 28)
          ..lineTo(64, 72)
          ..moveTo(26, 72)
          ..lineTo(74, 72)
          ..moveTo(56, 50)
          ..lineTo(57, 50);
      case Glyph.charm:
        p
          ..moveTo(50, 22)
          ..lineTo(66, 36)
          ..lineTo(62, 74)
          ..lineTo(38, 74)
          ..lineTo(34, 36)
          ..close()
          ..moveTo(42, 46)
          ..lineTo(58, 62)
          ..moveTo(58, 46)
          ..lineTo(42, 62);
    }
    canvas.drawPath(p, line);
  }

  @override
  bool shouldRepaint(covariant GlyphPainter oldDelegate) => false;
}
