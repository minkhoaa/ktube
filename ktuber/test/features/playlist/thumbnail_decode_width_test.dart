import 'package:cached_network_image/cached_network_image.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:ktuber/core/innertube/models/search_result_item.dart';
import 'package:ktuber/core/innertube/models/video_item.dart';
import 'package:ktuber/features/playlist/presentation/widgets/playlist_item_tile.dart';
import 'package:ktuber/features/search/presentation/widgets/discovery_result_card.dart';

void main() {
  testWidgets(
    'search and playlist images decode at the rendered width times DPR',
    (t) async {
      t.view.devicePixelRatio = 2;
      t.view.physicalSize = const Size(800, 1600);
      addTearDown(t.view.reset);
      const url = 'https://example.test/thumbnail.png';
      const video = VideoItem(
        id: 'video',
        title: 'Video',
        author: 'KT',
        duration: '4:00',
        thumbnailUrl: url,
      );

      void check(double width) {
        final image = find.byType(CachedNetworkImage);
        expect(t.getSize(image).width, width);
        expect(
          t.widget<CachedNetworkImage>(image).memCacheWidth,
          (width * 2).ceil(),
        );
      }

      Future<void> mount(Widget child, {double width = 350}) => t.pumpWidget(
        ProviderScope(
          child: MaterialApp(
            home: Scaffold(
              body: Center(
                child: SizedBox(width: width, child: child),
              ),
            ),
          ),
        ),
      );

      for (final (type, width) in [
        (SearchResultType.channel, 72.0),
        (SearchResultType.short, 86.0),
        (SearchResultType.playlist, 124.0),
      ]) {
        await mount(
          DiscoveryResultCard(
            item: SearchResultItem(
              type: type,
              id: type.name,
              title: type.name,
              thumbnailUrl: url,
            ),
          ),
        );
        check(width);
      }

      var tapped = 0;
      final tile = PlaylistItemTile(
        index: 1,
        video: video,
        onTap: () => tapped++,
      );
      await mount(tile);
      check(128);
      await mount(tile, width: 260);
      check(196);
      final image = find.byType(CachedNetworkImage);
      expect(t.getSize(image).aspectRatio, closeTo(16 / 9, .01));
      await t.tap(image);
      expect(tapped, 1);
      expect(t.takeException(), isNull);
    },
  );
}
