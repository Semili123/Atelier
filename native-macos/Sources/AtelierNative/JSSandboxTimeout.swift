import Foundation
import JavaScriptCore
import ObjectiveC.runtime
import Darwin

/// P1-13：为 JavaScriptCore 上下文组设置执行时间上限，防止插件死循环永久卡死主线程。
/// 使用 JavaScriptCore 导出的 C 符号（JSContextGetGroup / JSContextGroupSetExecutionTimeLimit）动态解析，
/// 不依赖私有头文件；符号不可用时安全退化为无限制。
enum JSExecutionTimeout {
    private typealias GlobalContextFn = @convention(c) (AnyObject, Selector) -> UnsafeMutableRawPointer?
    private typealias GetGroupFn = @convention(c) (UnsafeMutableRawPointer?) -> UnsafeMutableRawPointer?
    private typealias ShouldTerminateFn = @convention(c) (UnsafeMutableRawPointer?, UnsafeMutableRawPointer?) -> Bool
    private typealias SetLimitFn = @convention(c) (UnsafeMutableRawPointer?, Double, ShouldTerminateFn?, UnsafeMutableRawPointer?) -> Bool

    private static let terminateCallback: ShouldTerminateFn = { _, _ in true }

    private static let symbols: (getGroup: GetGroupFn, setLimit: SetLimitFn)? = {
        guard let handle = dlopen("/System/Library/Frameworks/JavaScriptCore.framework/JavaScriptCore", RTLD_LAZY),
              let g = dlsym(handle, "JSContextGetGroup"),
              let s = dlsym(handle, "JSContextGroupSetExecutionTimeLimit") else { return nil }
        return (unsafeBitCast(g, to: GetGroupFn.self), unsafeBitCast(s, to: SetLimitFn.self))
    }()

    static var isAvailable: Bool { symbols != nil }

    static func apply(to ctx: JSContext, seconds: Double) {
        guard let symbols, seconds > 0 else { return }
        let sel = Selector(("JSGlobalContextRef"))
        let method = class_getInstanceMethod(JSContext.self, sel)
        guard let method else { return }
        let imp = method_getImplementation(method)
        let getGlobal = unsafeBitCast(imp, to: GlobalContextFn.self)
        guard let global = getGlobal(ctx, sel) else { return }
        guard let group = symbols.getGroup(global) else { return }
        _ = symbols.setLimit(group, seconds, terminateCallback, nil)
    }

    static func remove(from ctx: JSContext) {
        guard let symbols else { return }
        let sel = Selector(("JSGlobalContextRef"))
        guard let method = class_getInstanceMethod(JSContext.self, sel) else { return }
        let imp = method_getImplementation(method)
        let getGlobal = unsafeBitCast(imp, to: GlobalContextFn.self)
        guard let global = getGlobal(ctx, sel), let group = symbols.getGroup(global) else { return }
        _ = symbols.setLimit(group, 0, nil, nil)
    }
}

extension JSContext {
    /// 带执行时限的 evaluateScript（默认 3 秒，防止插件死循环）。
    func atelierEvaluate(_ script: String, timeout: Double = 3.0) -> JSValue! {
        JSExecutionTimeout.apply(to: self, seconds: timeout)
        return evaluateScript(script)
    }
}
