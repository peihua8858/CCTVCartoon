import media from '@ohos.multimedia.media';
import { BusinessError } from '@ohos.base';
import { MethodCall, MethodCallHandler, MethodChannel, MethodResult } from '@ohos/flutter_ohos';
import { FlutterPlugin, FlutterPluginBinding } from '@ohos/flutter_ohos/src/main/ets/embedding/engine/plugins/FlutterPlugin';
import { SurfaceTextureEntry, TextureRegistry } from '@ohos/flutter_ohos/src/main/ets/view/TextureRegistry';

const CHANNEL_NAME = 'cn.qorder.animation/hls_player';
const PROGRESS_INTERVAL = 500;

export default class HlsPlayerOhosPlugin implements FlutterPlugin, MethodCallHandler {
  private channel: MethodChannel | null = null;
  private textures: TextureRegistry | null = null;
  private players = new Map<number, HlsMediaPlayer>();

  getUniqueClassName(): string {
    return 'HlsPlayerOhosPlugin';
  }

  onAttachedToEngine(binding: FlutterPluginBinding): void {
    this.channel = new MethodChannel(binding.getBinaryMessenger(), CHANNEL_NAME);
    this.channel.setMethodCallHandler(this);
    this.textures = binding.getTextureRegistry();
  }

  onDetachedFromEngine(binding: FlutterPluginBinding): void {
    this.channel?.setMethodCallHandler(null);
    this.channel = null;
    this.players.forEach((player) => player.dispose());
    this.players.clear();
    this.textures = null;
  }

  async onMethodCall(call: MethodCall, result: MethodResult): Promise<void> {
    const textureId = call.argument('textureId') as number | undefined;
    try {
      switch (call.method) {
        case 'initialize': {
          const url = call.argument('url') as string | undefined;
          if (!url || !url.startsWith('https://') || this.textures === null || this.channel === null) {
            result.error('invalid_url', '仅允许有效的 HTTPS 视频地址', null);
            return;
          }
          const id = this.textures.getTextureId();
          const entry = this.textures.registerTexture(id);
          const player = new HlsMediaPlayer(id, entry, this.channel, url);
          this.players.set(id, player);
          result.success({ textureId: id });
          void player.prepare();
          break;
        }
        case 'play':
        case 'pause': {
          const player = textureId === undefined ? undefined : this.players.get(textureId);
          if (player === undefined) {
            result.error('missing_player', '播放器实例不存在', null);
            return;
          }
          if (call.method === 'play') {
            player.play();
          } else {
            player.pause();
          }
          result.success(null);
          break;
        }
        case 'seekTo': {
          const player = textureId === undefined ? undefined : this.players.get(textureId);
          const position = call.argument('position') as number | undefined;
          if (player === undefined || position === undefined) {
            result.error('invalid_seek', '无法跳转播放位置', null);
            return;
          }
          player.seekTo(position);
          result.success(null);
          break;
        }
        case 'dispose': {
          const player = textureId === undefined ? undefined : this.players.get(textureId);
          if (player === undefined) {
            result.error('missing_player', '播放器实例不存在', null);
            return;
          }
          await player.dispose();
          this.players.delete(player.textureId);
          this.textures?.unregisterTexture(player.textureId);
          result.success(null);
          break;
        }
        default:
          result.notImplemented();
      }
    } catch (error) {
      result.error(
        'player_error',
        error instanceof Error ? error.message : String(error),
        null,
      );
    }
  }
}

class PlayerEvent {
  type: string;
  textureId: number;
  duration: number;
  width: number;
  height: number;
  playing: boolean;
  buffering: boolean;
  position: number;
  buffered: number;
  message: string;

  constructor(type: string) {
    this.type = type;
    this.textureId = 0;
    this.duration = 0;
    this.width = 0;
    this.height = 0;
    this.playing = false;
    this.buffering = false;
    this.position = 0;
    this.buffered = 0;
    this.message = '';
  }
}

interface CodedError {
  code: number;
  message?: string;
}

class HlsMediaPlayer {
  private avPlayer: media.AVPlayer | null = null;
  private progressTimer: number = -1;
  private preparing: Promise<void> | null = null;
  private prepared = false;
  private disposed = false;
  private duration = 0;
  private buffered = 0;
  textureId: number;
  private entry: SurfaceTextureEntry;
  private channel: MethodChannel;
  private url: string;

  constructor(
    textureId: number,
    entry: SurfaceTextureEntry,
    channel: MethodChannel,
    url: string,
  ) {
    this.textureId = textureId;
    this.entry = entry;
    this.channel = channel;
    this.url = url;
  }

  prepare(): Promise<void> {
    if (this.preparing === null) {
      this.preparing = this.open();
    }
    return this.preparing;
  }

  private async open(): Promise<void> {
    try {
      const player = await media.createAVPlayer();
      if (this.disposed) {
        await player.release();
        return;
      }
      this.avPlayer = player;
      this.bindEvents(player);
      const source = media.createMediaSourceWithUrl(this.url, {});
      // 起播/seek 后重播的水位线降到 0.3s，避免弱网下按 5s 码率水位等待。
      const strategy: media.PlaybackStrategy = {
        preferredBufferDurationForPlaying: 0.3,
      };
      await player.setMediaSource(source, strategy);
    } catch (error) {
      this.emitError(error);
    }
  }

  private bindEvents(player: media.AVPlayer): void {
    player.on('stateChange', (state: media.AVPlayerState) => {
      if (this.disposed) {
        return;
      }
      switch (state as string) {
        case 'initialized':
          player.surfaceId = this.entry.getSurfaceId().toString();
          player.prepare();
          break;
        case 'prepared': {
          this.prepared = true;
          this.duration = player.duration;
          const event = new PlayerEvent('prepared');
          event.duration = this.duration;
          event.width = player.width;
          event.height = player.height;
          this.emit(event);
          this.startProgressUpdates();
          break;
        }
        case 'playing': {
          const event = new PlayerEvent('playingChanged');
          event.playing = true;
          this.emit(event);
          break;
        }
        case 'paused': {
          const event = new PlayerEvent('playingChanged');
          event.playing = false;
          this.emit(event);
          break;
        }
        case 'completed': {
          const event = new PlayerEvent('playingChanged');
          event.playing = false;
          this.emit(event);
          this.emit(new PlayerEvent('completed'));
          break;
        }
        case 'error':
          this.emitError(new Error('视频解码或网络播放失败'));
          break;
      }
    });

    player.on('timeUpdate', (position: number) => {
      this.emitProgress(position);
    });

    player.on('bufferingUpdate', (type: media.BufferingInfoType, value: number) => {
      if (type === media.BufferingInfoType.BUFFERING_START) {
        const event = new PlayerEvent('bufferingChanged');
        event.buffering = true;
        this.emit(event);
      } else if (type === media.BufferingInfoType.BUFFERING_END) {
        const event = new PlayerEvent('bufferingChanged');
        event.buffering = false;
        this.emit(event);
      } else if (type === media.BufferingInfoType.CACHED_DURATION) {
        const position = Math.max(0, player.currentTime);
        this.buffered = this.duration > 0
          ? Math.min(1, (position + value) / this.duration)
          : 0;
      }
    });

    player.on('error', (error: BusinessError<void>) => {
      this.emitError(error);
    });
  }

  play(): void {
    if (this.disposed || this.avPlayer === null || !this.prepared) {
      return;
    }
    this.avPlayer.play();
  }

  pause(): void {
    if (this.disposed || this.avPlayer === null || !this.prepared) {
      return;
    }
    this.avPlayer.pause();
  }

  seekTo(position: number): void {
    if (this.disposed || this.avPlayer === null || !this.prepared) {
      return;
    }
    const target = Math.max(0, Math.min(position, this.duration));
    try {
      // 进度条拖动按前一关键帧跳转，避免 SEEK_CLOSEST 逐帧解码带来的起播延迟。
      this.avPlayer.seek(target, media.SeekMode.SEEK_PREV_SYNC);
    } catch (error) {
      this.emitError(error);
    }
  }

  private startProgressUpdates(): void {
    if (this.progressTimer !== -1) {
      return;
    }
    this.progressTimer = setInterval(() => {
      if (this.avPlayer !== null && this.prepared) {
        this.emitProgress(this.avPlayer.currentTime);
      }
    }, PROGRESS_INTERVAL);
  }

  private emitProgress(position: number): void {
    if (this.disposed) {
      return;
    }
    const event = new PlayerEvent('progress');
    event.position = Math.max(0, position);
    event.buffered = this.buffered;
    this.emit(event);
  }

  private emitError(error: Object): void {
    if (this.disposed) {
      return;
    }
    let detail = '';
    let message = String(error);
    if (error instanceof Error) {
      message = error.message;
    } else if (typeof error === 'object' && error !== null) {
      const coded = error as CodedError;
      if (typeof coded.code === 'number') {
        detail = `（${coded.code}）`;
        message = coded.message ?? String(error);
      }
    }
    const event = new PlayerEvent('error');
    event.message = `视频解码或网络播放失败${detail}：${message}`;
    this.emit(event);
  }

  private emit(event: PlayerEvent): void {
    if (this.disposed) {
      return;
    }
    event.textureId = this.textureId;
    this.channel.invokeMethod('event', event);
  }

  async dispose(): Promise<void> {
    if (this.disposed) {
      return;
    }
    this.disposed = true;
    if (this.progressTimer !== -1) {
      clearInterval(this.progressTimer);
      this.progressTimer = -1;
    }
    if (this.preparing !== null) {
      await this.preparing;
    }
    if (this.avPlayer !== null) {
      await this.avPlayer.release();
      this.avPlayer = null;
    }
    this.prepared = false;
  }
}
