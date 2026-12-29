import 'dart:math';

import 'package:flame/components.dart';
import 'package:flutter/material.dart';

import '../../../../core/utils/text_cache.dart';
import '../spirit_world_game.dart';
import 'character_sprites.dart';

/// 🤝 Another pastor in the shared city (multiplayer, #258).
///
/// Seen from the visible world: the pastor – or, while they pray in the
/// invisible world, kneeling in a golden glow 🙏. Seen from the invisible
/// world: a light – bright while they fight there too, a small spark while
/// they work in the visible city.
class RemotePastorComponent extends PositionComponent with HasGameReference<SpiritWorldGame> {
  RemotePastorComponent(this.id, Vector2 at)
      : super(position: at.clone(), size: Vector2.all(20), anchor: Anchor.center, priority: 95);

  final int id;

  /// Where the last update put them; they glide there.
  final Vector2 target = Vector2.zero();

  /// In the invisible world?
  bool inSpirit = false;

  final CharacterAnimator _anim = CharacterAnimator();
  double _t = 0;

  /// One colour per pastor, so friends can tell each other apart.
  static const _colors = [Colors.lightBlueAccent, Colors.orangeAccent, Colors.pinkAccent,
    Colors.lightGreenAccent, Colors.purpleAccent, Colors.yellowAccent, Colors.cyanAccent, Colors.redAccent];
  Color get color => _colors[id % _colors.length];

  void moveTo(double x, double y, {required bool spirit}) {
    if (target.isZero()) position.setValues(x, y);
    target.setValues(x, y);
    inSpirit = spirit;
  }

  @override
  void update(double dt) {
    _t += dt;
    final d = target - position;
    // Far off (teleport, faint): jump; else glide at walking pace.
    if (d.length > 400) {
      position.setFrom(target);
    } else if (d.length > 0.5) {
      position.add(d * min(1.0, dt * 8));
    }
    _anim.update(dt, position);
  }

  final Paint _glow = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8);
  final Paint _ring = Paint()
    ..style = PaintingStyle.stroke
    ..strokeWidth = 2;

  @override
  void render(Canvas canvas) {
    final c = (size / 2).toOffset();
    if (game.isSpiritualWorld) {
      final pulse = 1 + 0.15 * sin(_t * 3);
      _glow.color = (inSpirit ? Colors.amberAccent : Colors.white).withValues(alpha: inSpirit ? 0.8 : 0.5);
      canvas.drawCircle(c, (inSpirit ? 12 : 5) * pulse, _glow);
      _ring.color = color;
      canvas.drawCircle(c, inSpirit ? 11 : 6, _ring);
      return;
    }
    _ring.color = color.withValues(alpha: 0.8);
    canvas.drawCircle(c, 13, _ring);
    if (inSpirit) {
      _glow.color = Colors.amberAccent.withValues(alpha: 0.35 + 0.15 * sin(_t * 2));
      canvas.drawCircle(c, 16, _glow);
      final tp = TextCache.get('🙏', const TextStyle(fontSize: 16));
      tp.paint(canvas, Offset(c.dx - tp.width / 2, c.dy - tp.height / 2));
      return;
    }
    if (!CharacterSprites.render(canvas, CharacterSprites.pastor, _anim, size)) {
      canvas.drawCircle(c, size.x / 2, Paint()..color = color);
    }
  }
}
