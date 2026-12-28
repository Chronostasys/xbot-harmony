/**
 * 最小 SDK stub —— 只为「用 tsc 静态检查 core/ 里的 ArkTS（纯 TS 部分）」。
 *
 * 为什么不直接用官方 d.ts：官方 SDK 在 CI 镜像里才有（本机没有 SDK）。
 * 这里按**我们实际用到的 API 面**声明，用来抓自己代码里的类型/拼写错误
 * （SDK 行为一致性仍需 CI 真编译把关）。
 *
 * ⚠️ 本文件不参与打包，只被 tools/typecheck/check.sh 使用。
 */
declare module '@kit.NetworkKit' {
  export namespace http {
    export enum RequestMethod { GET = 'GET', POST = 'POST', DELETE = 'DELETE' }
    export enum HttpDataType { STRING = 0, OBJECT = 1, ARRAY_BUFFER = 2 }
    // 真实 SDK：HTTP 协议版本（0/1/2）。core/sse.ets 用它强制 HTTP/1.1。
    export enum HttpProtocol { HTTP1_1 = 0, HTTP2 = 1, HTTP3 = 2 }
    export interface HttpRequestOptions {
      method?: RequestMethod | string;
      header?: Record<string, string> | Object;
      extraData?: string | Object | ArrayBuffer;
      expectDataType?: HttpDataType;
      connectTimeout?: number;
      readTimeout?: number;
      usingProtocol?: HttpProtocol;
    }
    export interface HttpResponse {
      result: string | Object | ArrayBuffer;
      responseCode: number;
      header: Object;
    }
    export interface HttpRequest {
      request(url: string, options?: HttpRequestOptions): Promise<HttpResponse>;
      // 真实 SDK 是 AsyncCallback<number>：err 为 BusinessError（有 code/message）
      requestInStream(url: string, options: HttpRequestOptions,
        callback: (err: { code: number; message: string }, data: number) => void): void;
      on(type: 'dataReceive', callback: (data: ArrayBuffer) => void): void;
      on(type: 'dataEnd', callback: () => void): void;
      on(type: 'headersReceive', callback: (header: Object) => void): void;
      off(type: 'dataReceive', callback?: (data: ArrayBuffer) => void): void;
      off(type: 'dataEnd', callback?: () => void): void;
      off(type: 'headersReceive', callback?: (header: Object) => void): void;
      destroy(): void;
    }
    export function createHttp(): HttpRequest;
  }
  export namespace webSocket {
    export interface WebSocket {
      connect(url: string, callback: (err: Object, ok: boolean) => void): void;
      send(data: string): Promise<boolean>;
      close(options?: Object): Promise<boolean>;
      on(type: string, callback: (value: Object) => void): void;
      off(type: string, callback?: (value: Object) => void): void;
    }
    export function createWebSocket(): WebSocket;
  }
}

declare module '@kit.ArkTS' {
  export namespace util {
    export interface DecodeToStringOptions { stream?: boolean }
    export class TextEncoder {
      constructor(encoding?: string);
      encode(input?: string): Uint8Array;
      encodeInto(input?: string): Uint8Array;
      readonly encoding: string;
    }

    export class TextDecoder {
      static create(encoding?: string, options?: Object): TextDecoder;
      decodeToString(input: Uint8Array, options?: DecodeToStringOptions): string;
      decodeWithStream(input: Uint8Array, options?: DecodeToStringOptions): string;
    }
  }
}

declare module '@kit.ArkData' {
  export namespace preferences {
    export interface Options { name: string }
    export type ValueType = number | string | boolean | Array<number> | Array<string> | Array<boolean>;
    export interface Preferences {
      getSync(key: string, defValue: ValueType): ValueType;
      putSync(key: string, value: ValueType): void;
      flush(): Promise<void>;
    }
    export function getPreferences(context: Object, options: Options): Promise<Preferences>;
    /**
     * 同步版 —— **必须声明**。
     *
     * `EntryAbility.onCreate` 需要在 `loadContent` **之前**读缓存主题/系统色，
     * 否则首帧会先按默认色渲染再跳色（闪色）。这条要求只能由同步 API 满足。
     * 若 stub 不声明它，产品代码会被测试基建逼着写成异步 —— **因果颠倒**：
     * 测试桩是给产品代码兜底的，不该反过来限制产品设计。
     */
    export function getPreferencesSync(context: Object, options: Options): Preferences;
  }
}

declare module '@kit.AbilityKit' {
  export namespace common {
    /**
     * `common.Context` 是**真实** SDK 类型（`@ohos.app.ability.common`）。
     * 它的缺失会让「只接 `common.Context` 的纯函数」在离线检查里报 TS2694，
     * 从而逼着调用方改签名 —— 又是测试基建限制产品设计，必须补上。
     */
    export class Context {
      readonly filesDir: string;
      readonly cacheDir: string;
      readonly tempDir: string;
    }
    export class UIAbilityContext extends Context {
      readonly eventHub?: Object;
    }
  }
  export namespace AbilityConstant {
    export interface LaunchParam { launchReason?: number }
  }
  export class UIAbility {
    context: common.UIAbilityContext;
    onCreate(want: Object, launchParam: AbilityConstant.LaunchParam): void;
    onDestroy(): void;
    onWindowStageCreate(windowStage: Object): void;
    onWindowStageDestroy(): void;
    onForeground(): void;
    onBackground(): void;
  }
  export interface Want { bundleName?: string }
}

declare module '@kit.ArkUI' {
  export namespace window {
    export interface Window {
      setWindowLayoutFullScreen(isLayoutFullScreen: boolean): Promise<void>;
      setWindowSystemBarProperties(props: Object): Promise<void>;
    }
    export interface WindowStage {
      loadContent(path: string, callback: (err: Object) => void): void;
      getMainWindowSync(): Window;
    }
  }
  export namespace promptAction {
    export interface ShowToastOptions { message: string; duration?: number }
    export function showToast(options: ShowToastOptions): void;
  }
}

declare module '@kit.BasicServicesKit' {
  export interface BusinessError {
    code: number;
    message: string;
    name?: string;
  }
  // 设备信息（真源 `@ohos.deviceInfo.d.ts`；`core/pushreg.ets` 用它拼设备显示名/版本）。
  export namespace deviceInfo {
    const brand: string;
    const marketName: string;
    const productModel: string;
    const osFullName: string;
  }
}

declare module '@kit.PerformanceAnalysisKit' {
  export namespace hilog {
    export function info(domain: number, tag: string, format: string, ...args: Object[]): void;
    export function warn(domain: number, tag: string, format: string, ...args: Object[]): void;
    export function error(domain: number, tag: string, format: string, ...args: Object[]): void;
  }
}

declare module '@kit.ArkWeb' {
  export namespace webview {
    export class WebviewController {
      refresh(): void;
      loadUrl(url: string): void;
    }
  }
}

// ── Push Kit（`core/pushreg.ets` 用）：仅声明我们用到的面 ──────────────────────────
// 真源：`$SDK/default/hms/ets/api/@hms.core.push.pushService.d.ts`（`@since 4.0.0(10)`）。
// ⛔ 只声明 `getToken`：App 侧只用它（本机 Push Token 只能端侧取，见 pushreg.ets 文件头）。
declare module '@kit.PushKit' {
  export namespace pushService {
    export function getToken(): Promise<string>;
    export function getToken(callback: (err: Object, token: string) => void): void;
    export function deleteToken(): Promise<void>;
  }
}
