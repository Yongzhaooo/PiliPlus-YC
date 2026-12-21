import 'package:PiliPlus/utils/grid.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  testWidgets('countToFill rounds up to whole rows of the real layout', (
    tester,
  ) async {
    final delegate = SliverGridDelegateWithExtentAndRatio(
      maxCrossAxisExtent: 240,
      mainAxisSpacing: 8,
      crossAxisSpacing: 8,
      childAspectRatio: 16 / 10,
      mainAxisExtent: 90,
    );
    expect(delegate.countToFill(600), isNull);

    // 测试窗口 800x600：4 列，每行高 (800 - 24) / 4 / 1.6 + 90 + 8 = 219.25
    await tester.pumpWidget(
      Directionality(
        textDirection: TextDirection.ltr,
        child: CustomScrollView(
          slivers: [
            SliverGrid.builder(
              gridDelegate: delegate,
              itemCount: 10,
              itemBuilder: (_, _) => const SizedBox(),
            ),
          ],
        ),
      ),
    );
    expect(delegate.countToFill(600 * 3 / 4), 12);
    expect(delegate.countToFill(400), 8);
  });
}
