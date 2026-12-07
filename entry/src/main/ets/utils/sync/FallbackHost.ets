import { FallbackRequest, FallbackResult, SyncFallbackHost } from './SyncTypes';

/**
 * 兜底宿主注册表。HTTP 路径无法继续（验证码/未确认页面）时，
 * AutoSyncManager 通过这里请求一次可见页面；页面本身由 UI 层实现。
 * 同一时刻只允许一个兜底页面，串行等待由调用方保证。
 */
class FallbackHostRegistry {
  private host: SyncFallbackHost | null = null;

  register(host: SyncFallbackHost): void {
    this.host = host;
  }

  unregister(host?: SyncFallbackHost): void {
    if (host === undefined || this.host === host) {
      this.host = null;
    }
  }

  isAvailable(): boolean {
    return this.host !== null;
  }

  async run(request: FallbackRequest): Promise<FallbackResult> {
    const host = this.host;
    if (host === null) {
      return { requestId: request.requestId, ok: false, detail: '兜底页面未注册' };
    }
    try {
      return await host.run(request);
    } catch (error) {
      const err = error as Error;
      return { requestId: request.requestId, ok: false, detail: err.message ?? '兜底页面执行失败' };
    }
  }
}

export default new FallbackHostRegistry();