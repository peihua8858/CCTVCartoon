import 'package:cctv_animation/models/catalog.dart';

String episodeLabel(CctvEpisode episode, int index) {
  final title = episode.title.trim();
  final numbered = RegExp(r'^第\s*[0-9一二三四五六七八九十百千零两]+\s*集').hasMatch(title);
  if (numbered) return title;
  return '第 ${index + 1} 集 | $title';
}

String formatDuration(Duration duration) {
  final hours = duration.inHours;
  final minutes = duration.inMinutes.remainder(60).toString().padLeft(2, '0');
  final seconds = duration.inSeconds.remainder(60).toString().padLeft(2, '0');
  return hours > 0 ? '$hours:$minutes:$seconds' : '$minutes:$seconds';
}
