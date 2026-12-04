/// 按视频 guid 记录上次播放到的位置（毫秒）。
///
/// 列表页、合集页、全屏页可能同时存在同一个视频的多个播放器，
/// 通过这层共享状态让它们恢复到同一个进度。
class VideoResumePositions {
  VideoResumePositions._();

  /// 最多记住多少个视频的续播位置。
  static const maxEntries = 100;

  static final Map<String, int> _positions = {};

  static int? of(String guid) => _positions[guid];

  static void save(String guid, int milliseconds) {
    if (milliseconds <= 0) return;
    _positions[guid] = milliseconds;
    while (_positions.length > maxEntries) {
      _positions.remove(_positions.keys.first);
    }
  }

  static void remove(String guid) {
    _positions.remove(guid);
  }

  static void clear() {
    _positions.clear();
  }
}
