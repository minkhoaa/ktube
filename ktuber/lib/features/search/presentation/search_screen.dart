import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../providers/search_provider.dart';
import '../../player/providers/player_provider.dart';
import '../../feed/presentation/widgets/video_card.dart';

class SearchScreen extends ConsumerStatefulWidget {
  const SearchScreen({super.key});

  @override
  ConsumerState<SearchScreen> createState() => _SearchScreenState();
}

class _SearchScreenState extends ConsumerState<SearchScreen> {
  final TextEditingController _controller = TextEditingController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final searchState = ref.watch(searchProvider);

    return Scaffold(
      backgroundColor: const Color(0xFF0F0F0F),
      appBar: AppBar(
        backgroundColor: const Color(0xFF0F0F0F),
        elevation: 0,
        title: TextField(
          controller: _controller,
          style: const TextStyle(color: Colors.white),
          decoration: InputDecoration(
            hintText: 'Tìm kiếm trên KTuber...',
            hintStyle: const TextStyle(color: Colors.white54),
            border: InputBorder.none,
            suffixIcon: _controller.text.isNotEmpty
                ? IconButton(
                    icon: const Icon(Icons.clear, color: Colors.white70),
                    onPressed: () {
                      _controller.clear();
                      ref.read(searchProvider.notifier).clear();
                    },
                  )
                : null,
          ),
          onChanged: (text) {
            ref.read(searchProvider.notifier).onQueryChanged(text);
          },
          onSubmitted: (query) {
            ref.read(searchProvider.notifier).performSearch(query);
          },
        ),
      ),
      body: Builder(
        builder: (context) {
          if (searchState.isLoading) {
            return const Center(
              child: CircularProgressIndicator(color: Colors.red),
            );
          }

          // Show suggestions when typing
          if (searchState.suggestions.isNotEmpty && searchState.results.isEmpty) {
            return ListView.builder(
              itemCount: searchState.suggestions.length,
              itemBuilder: (context, index) {
                final suggestion = searchState.suggestions[index];
                return ListTile(
                  leading: const Icon(Icons.search, color: Colors.white54),
                  title: Text(
                    suggestion,
                    style: const TextStyle(color: Colors.white),
                  ),
                  trailing: const Icon(Icons.north_west, color: Colors.white38, size: 18),
                  onTap: () {
                    _controller.text = suggestion;
                    ref.read(searchProvider.notifier).performSearch(suggestion);
                  },
                );
              },
            );
          }

          // Show search results
          if (searchState.results.isNotEmpty) {
            return ListView.separated(
              padding: const EdgeInsets.only(bottom: 80),
              itemCount: searchState.results.length,
              separatorBuilder: (context, index) => const Divider(
                color: Colors.black,
                height: 8,
                thickness: 8,
              ),
              itemBuilder: (context, index) {
                final video = searchState.results[index];
                return VideoCard(
                  video: video,
                  onTap: () {
                    ref.read(playerProvider.notifier).playVideo(video);
                    ref.read(playerExpandedProvider.notifier).state = true;
                  },
                );
              },
            );
          }

          return const Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Icon(Icons.search, color: Colors.white24, size: 64),
                SizedBox(height: 12),
                Text(
                  'Nhập từ khóa để tìm kiếm video',
                  style: TextStyle(color: Colors.white54),
                ),
              ],
            ),
          );
        },
      ),
    );
  }
}
