/**
 * Copyright (C) 2026 Huawei Device Co., Ltd.
 *
 * Redistribution and use in source and binary forms, with or without modification,
 * are permitted provided that the following conditions are met:
 *
 *  * Redistributions of source code must retain the above copyright
 * notice, this list of conditions and the following disclaimer.
 *  * Redistributions in binary form must reproduce the above
 * copyright notice, this list of conditions and the following
 * disclaimer in the documentation and/or other materials provided
 * with the distribution.
 *  * Neither the name of Google Inc. nor the names of its
 * contributors may be used to endorse or promote products derived
 * from this software without specific prior written permission.
 *
 * THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" AND
 * ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE IMPLIED
 * WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE ARE
 * DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT OWNER OR CONTRIBUTORS BE LIABLE FOR
 * ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR CONSEQUENTIAL DAMAGES
 * (INCLUDING, BUT NOT LIMITED TO, PROCUREMENT OF SUBSTITUTE GOODS OR SERVICES;
 * LOSS OF USE, DATA, OR PROFITS; OR BUSINESS INTERRUPTION) HOWEVER CAUSED AND ON
 * ANY THEORY OF LIABILITY, WHETHER IN CONTRACT, STRICT LIABILITY, OR TORT
 * (INCLUDING NEGLIGENCE OR OTHERWISE) ARISING IN ANY WAY OUT OF THE USE OF THIS
 * SOFTWARE, EVEN IF ADVISED OF THE POSSIBILITY OF SUCH DAMAGE.
 * */

import { FlutterAbility, MethodCall, MethodChannel, MethodResult } from '@ohos/flutter_ohos'
import { GeneratedPluginRegistrant } from '../plugins/GeneratedPluginRegistrant';
import FlutterEngine from '@ohos/flutter_ohos/src/main/ets/embedding/engine/FlutterEngine';
import { deviceInfo } from '@kit.BasicServicesKit';
import window from '@ohos.window';
import { BusinessError } from '@ohos.base';

const DEVICE_CHANNEL = 'cn.qorder.animation/device';
const SCREEN_CHANNEL = 'cn.qorder.animation/screen';

export default class EntryAbility extends FlutterAbility {
  private deviceChannel: MethodChannel | null = null;
  private screenChannel: MethodChannel | null = null;

  configureFlutterEngine(flutterEngine: FlutterEngine) {
    super.configureFlutterEngine(flutterEngine)
    GeneratedPluginRegistrant.registerWith(flutterEngine)
    // 手机/平板/电视共用一套 UI 代码，由 Dart 侧按设备类型切换交互方式。
    this.deviceChannel = new MethodChannel(flutterEngine.dartExecutor, DEVICE_CHANNEL)
    this.deviceChannel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        if (call.method === 'getDeviceType') {
          result.success(deviceInfo.deviceType)
        } else {
          result.notImplemented()
        }
      }
    })
    // 视频播放期间保持屏幕常亮，暂停后取消并恢复系统原本的自动息屏。
    this.screenChannel = new MethodChannel(flutterEngine.dartExecutor, SCREEN_CHANNEL)
    this.screenChannel.setMethodCallHandler({
      onMethodCall: (call: MethodCall, result: MethodResult): void => {
        if (call.method !== 'setKeepAwake') {
          result.notImplemented()
          return
        }
        const enabled = call.argument('enabled') as boolean
        window.getLastWindow(this.context).then((mainWindow: window.Window) => {
          return mainWindow.setWindowKeepScreenOn(enabled === true)
        }).then(() => {
          result.success(null)
        }).catch((error: BusinessError) => {
          result.error('keep_awake_failed', error.message ?? String(error), null)
        })
      }
    })
  }
}
