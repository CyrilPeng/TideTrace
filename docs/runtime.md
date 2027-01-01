# 受限 JavaScript 运行时

对应 [V01 与 X01–X04](06-delivery.md) 的 M0 验证。包名为 `tidetrace_runtime`，脚本子集版本为 1。宿主在启动脚本前核对版本、身份、能力和授权，按[来源契约](04-protocol.md)或[插件权限](07-plugin-ecosystem.md)裁剪输入。版本不兼容、隔离不可用或执行失败时，停止该任务，保留上次有效结果。新增语法在宿主和 SDK 确认支持后才能使用。

## 调用

```dart
import 'package:tidetrace_runtime/tidetrace_runtime.dart';

Future<Object?> normalize(Object? data) async {
  const runtime = ScriptRuntime();
  return runtime.run('''
    return input.items.map(item => ({
      title: item.title.trim(),
      url: item.url.trim(),
      text: item.text.trim()
    })).filter(item => item.title.length > 0);
  ''', data);
}
```

传入 `{"items":[{"title":" 潮汐 ","url":" https://example.org/a ","text":" 摘要 "},{"title":" ","url":"","text":""}]}` 后返回 `[{"title":"潮汐","url":"https://example.org/a","text":"摘要"}]`。URL 仅作为字符串处理。宿主负责校验返回字段、链接和归属，整批通过后再写入。

分享插件只接收当前获准的字段。作者缺失时省略署名行，实际分享由宿主在用户确认后执行。

```js
const author = (input.author ?? "").trim();
return [input.title.trim(), author, input.url].filter(line => line.length > 0).join("\n");
```

简易入口为 `Future<Object?> run(String script, Object? input)`。需要取消时改用 `ScriptTask start(String script, Object? input)`，把 `task.cancel` 绑定到取消操作，等待 `task.result`。每个任务单独结束，重复取消安全。示例中的取消事件来自宿主。

```dart
Future<Object?> runUntilCancelled(
  String script,
  Object? input,
  Stream<void> cancelEvents,
) async {
  final task = const ScriptRuntime().start(script, input);
  final subscription = cancelEvents.listen((_) => task.cancel());
  try {
    return await task.result;
  } finally {
    await subscription.cancel();
  }
}
```

## 版本 1 语法

- 入口为一个表达式或 `return 表达式;`。前面可以有带分号的 `const 名称 = 表达式;`。唯一外部变量是只读的 `input`。输入为普通 JSON 树，键为字符串，数字有限。传入普通 Dart 集合，避免包含惰性计算或自定义访问器的宿主对象。
- 支持布尔值、`null`、十进制数、单引号和双引号字符串、数组、对象、括号、字段与下标读取、`length`、`?:`、`??`、`&&`、`||`、`!`、`===`、`!==`、比较和 `+ - * / %`。缺失字段和越界索引用 `??` 提供默认值，直接输出缺失值会失败。
- 数组支持 `map`、`filter`、`slice`、`join`。前两者使用内联箭头函数，允许参数 `item` 或 `(item, index)`。返回对象用 `item => ({title: item.title})`。字符串支持 `trim`、`toLowerCase`、`toUpperCase`、`slice`、`includes`、`startsWith`、`endsWith`。
- 用 `Number`、`String`、`Boolean` 显式转换。算术只接受数值，字符串拼接和 `join` 使用基本值。数值计算遵循有限双精度范围，长 ID 请用字符串。比较使用同类字符串或数值。
- 完整解析通过后才执行。循环、赋值、通用函数、动态执行、模块、原型、正则、异步任务和未列出的 API 均拒绝。脚本没有网络、文件、系统命令、存储、宿主回调或其他任务入口。来源和插件使用不同的输入快照，宿主分别管理授权。

## 资源与故障

每个任务单独启动 Dart isolate。调用时先同步检查源码长度，按预算复制输入快照，再将脚本、数据和剩余预算发送到暂停的 isolate。宿主确认任务仍有效后恢复执行。计时从调用开始，覆盖输入、启动、解析、执行和输出。取消或超时通过 `Isolate.kill(priority: Isolate.immediate)` 请求终止，丢弃迟到结果。解释器同时用单调时钟检查期限。宿主应先限制响应体与并发任务数，在授权撤销或页面退出时取消相关任务。

| 构造参数 | 默认值 | 约束 |
| --- | --- | --- |
| `maxSourceLength` | 16,384 | UTF-16 码元，最多 65,536 |
| `maxSteps` | 200,000 | 输入、词法、表达式、循环元素、字符串工作量和输出共用，最多 2,000,000 |
| `maxMemoryBytes` | 4 MiB | 累计逻辑分配预算，最多 16 MiB |
| `timeout` | 2 秒 | 包括输入快照、isolate 启动和输出，最多 10 秒 |

内存按源码、词法及表达式节点、集合槽位、字符串和 JSON 副本预扣。输出按展开后的每个出现位置计费，限制重复引用导致的体积放大。数据、表达式解析与求值各限 64 层。Dart isolate 共享进程，VM 本身、调度、垃圾回收和平台的进程内存占用需在设备上另测，逻辑预算无法提供进程级 RSS 硬上限。

失败通过 `ScriptException` 返回，`offset` 从零开始按源码 UTF-16 码元定位。错误消息只给出受控说明，避免记录输入、正文和完整脚本。

| `code` | 处理 |
| --- | --- |
| `syntax`、`denied`、`type` | 修正语法、越权访问或数据类型。未执行的分支也要符合语法和名称限制 |
| `invalidInput`、`invalidOutput` | 检查 JSON 类型、循环引用、缺失字段和非有限数值 |
| `sourceLimit`、`depthLimit`、`stepLimit`、`memoryLimit`、`timeout` | 终止本次任务，缩小单批输入或简化脚本 |
| `cancelled` | 取消本次调用，保留已有数据 |
| `invalidLimits`、`unavailable` | 检查宿主预算或隔离环境，暂停受影响的执行入口 |

## 平台与验收

本包使用 Dart 3.11.4 的 `dart:isolate` 和标准库，目标宿主为 Flutter 3.41.6。M0 选择纯 Dart 解释器，所有可调用操作由语法白名单和数据类型决定。对照调研中，[jsf 1.2.1](https://pub.dev/documentation/jsf/1.2.1/jsf/JsWorker/dispose.html) 的 worker 通过端口发送关闭消息，同步原生调用期间可能延迟处理。[QuickJS-NG 0.19.0](https://github.com/quickjs-ng/quickjs/blob/v0.19.0/quickjs.h#L1257) 提供中断回调、内存和栈限制，完整引擎仍需实现任务级截止时间、跨线程取消和平台隔离。当前子集遇到不支持的语法直接返回错误。

Windows、Android、iOS、macOS、Linux 共用同一包。鸿蒙实验另验适配 SDK、isolate 启停与预算行为。iOS 的外部脚本分发和插件权限还需结合目标渠道核对 [App Review Guidelines 2.5.2 与 4.7](https://developer.apple.com/app-store/review/guidelines/)。

工作区解析依赖后，在 `packages/tidetrace_runtime` 执行 `dart analyze` 和 `dart test`。逐端重放合成列表、分页、详情、分享、拒绝越权、资源超限、主动取消和失败后继续阅读。五端与鸿蒙分别记录环境与结果，目标渠道的脚本能力按[平台计划](14-platforms.md)另验。
