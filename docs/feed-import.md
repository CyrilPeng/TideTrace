# 私人订阅导入与阅读

[订阅交互](02-experience.md) · [来源契约](04-protocol.md) · [验收 S01、R03](06-delivery.md) · [阅读回退](08-reading.md) · [隐私](11-sync-privacy.md)

客户端从 `package:tidetrace/feeds/feeds.dart` 调用同步、纯本地的转换函数。宿主负责解码字节、限制下载、用户确认、保存和逐源刷新。来源只来自调用者输入，用户主动添加的公开 RSS 也只按私人订阅处理。

## 导入预览与重导

1. 单个地址用 `normalizeFeedUri(value)`。接受绝对 HTTP(S) 地址，统一协议、主机、默认端口、根路径和点路径，去除片段与已知跟踪参数。保留路径大小写、尾斜杠、参数顺序、多值和空值。拒绝内嵌账号密码、非法端口和畸形转义。
2. `parseOpml(raw, existing: urls)` 同样归一已有地址。新增项按首次出现排列，同址合并不同分组，保留最先提供的名称。嵌套文件夹的各级名称映射为独立组，顺序去重。重复项和错误按正文中从 1 起的 outline 序号定位，包含文件夹。取消只需丢弃结果。要给已有订阅合并分组，可省略 `existing` 获取全部去重后的来源，由宿主按规范地址匹配并在确认后合并。
3. `exportOpml(sources)` 输出 OPML 2.0，仅含用户提供的来源和分组。同一来源可出现在多个文件夹中，重导时合并。常见令牌、签名、会话或密钥参数会使整个地址在 OPML 预览和导出时跳过。导出前可按有效来源去重计数，和重读结果比较以提示跳过。单独配置的私人地址保留有语义的参数，宿主将其视为私密数据。参数名检测无法识别任意自定义凭据，分享前仍需预览。

## 解析与原站回退

```dart
import 'package:tidetrace/feeds/feeds.dart';

ParsedFeed readSource(String raw, String url) =>
    parseFeed(raw, normalizeFeedUri(url));

ImportPlan preview(String opml, Set<String> urls) =>
    parseOpml(opml, existing: urls);

List<Map<String, dynamic>> readPage(String html, Uri page) =>
    articleBlocks(html, page, extract: true);
```

- RSS 2.0、Atom、JSON Feed 1 和 1.1 各自保留来源顺序。按 GUID、Atom ID 或 JSON Feed ID 去重，缺失时依次取规范原文链接、来源与标题及原始时间的稳定摘要。同一批取首个有效条目。宿主按来源隔离 ID。无时区、越界或无效时间返回 `null`，有效时间统一为 UTC。
- 正文优先使用 RSS 的 `content:encoded`，缺失时可读 `description`。Atom 和 JSON Feed 的纯摘要条目保留摘要和可用原文地址，正文为空。文本类型按纯文字处理。HTML 只输出原生块，使用 `type`、`text` 和可选 `url`。类型包括 `heading`、`paragraph`、`quote`、`list`、`code`、`link`、`image`。图片说明及版权文字跟随阅读顺序。
- `articleBlocks(html, base)` 转换来源片段。逐源偏好允许且页面可处理时，宿主传入设备已取得的网页及其最终地址，启用 `extract: true`。优先选择文章容器和主要内容，忽略导航、隐藏区、脚本、表单、嵌入对象和明显跟踪像素。遇到登录或付费提示、正文不足时返回空列表。宿主保留来源正文、摘要和原网页入口，允许读者直接打开原站。
- 整份格式错误、外部实体声明或预算超限抛出中文 `FormatException`，保留上次成功数据。OPML 局部地址错误只计入 `errors`。异常和诊断不回显输入。宿主按需在可取消的隔离任务中调用，负责网络权限、重定向和资源加载检查。

## 离线验收

在 `apps/tidetrace` 运行 `flutter test --no-pub test/feeds` 和 `dart analyze --fatal-infos lib/feeds test/feeds`。用合成输入核对以下结果。

| 场景 | 可观察结果 |
| --- | --- |
| S01 混合导入、取消、重导 | 正常项可单独确认，已有地址和文件内重复项可定位，组名及 XML 特殊字符可往返，原集合保持原值 |
| S01 异常来源 | 拒绝错误根节点、畸形数据、DTD、超深及超大输入，错误信息中不出现私密原文 |
| S01 刷新与修订 | 重复条目只出现一次，原始 ID 稳定，时区正确，坏日期不挤掉其他条目 |
| R03 阅读 | 安全相对链接按原站解析，引用、代码、署名及图注可读，链接卡和登录页可回退原站 |
