import 'package:flame/components.dart';
import 'package:flutter/material.dart';

import '../../domain/city_generation/city_layout.dart';
import '../spirit_world_game.dart';
import 'cell_component.dart';

/// 🌉 The bridge out of the won city (playtest 2026-12-13): planks over
/// the forest and the border river, [CityLayout.bridge]. Walking over it
/// leads on to the next city.
class BridgeComponent extends PositionComponent with HasGameReference<SpiritWorldGame> {
  BridgeComponent(this.layout)
      : super(
          position: Vector2(layout.bridge.fromX * CellComponent.cellSize,
              (layout.bridge.y - CityLayout.bridgeHalfWidth) * CellComponent.cellSize),
          size: Vector2((layout.bridge.toX - layout.bridge.fromX + 1) * CellComponent.cellSize,
              (CityLayout.bridgeHalfWidth * 2 + 1) * CellComponent.cellSize),
          priority: 6,
        );

  final CityLayout layout;

  static final Paint _deck = Paint()..color = const Color(0xFF8D6E63);
  static final Paint _plank = Paint()
    ..color = const Color(0xFF5D4037)
    ..strokeWidth = 2;
  static final Paint _rail = Paint()..color = const Color(0xFF4E342E);

  late final TextPainter _sign = TextPainter(
    text: const TextSpan(text: '🌉', style: TextStyle(fontSize: 40)),
    textDirection: TextDirection.ltr,
  )..layout();

  @override
  void render(Canvas canvas) {
    if (game.isSpiritualWorld) return;
    canvas.drawRect(size.toRect(), _deck);
    for (var x = 0.0; x < size.x; x += 8) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.y), _plank);
    }
    canvas.drawRect(Rect.fromLTWH(0, 0, size.x, 4), _rail);
    canvas.drawRect(Rect.fromLTWH(0, size.y - 4, size.x, 4), _rail);
    _sign.paint(canvas, Offset(size.x - _sign.width - 4, (size.y - _sign.height) / 2));
  }
}
