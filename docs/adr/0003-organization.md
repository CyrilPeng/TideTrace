# ADR 0003 · 潮迹归属知享造物局

2027-01-02 已采纳

## 决策

[知享造物局](https://github.com/KnowAndShare-Dev) 统一维护潮迹，本仓的规范地址为 [TideTrace](https://github.com/KnowAndShare-Dev/TideTrace)。客户端、公开协议和两套 SDK 由主仓维护，网站与插件市场分别在 TideTrace-Web、TideTrace-Plugins 协作。官方运营服务继续独立私有维护。仓库迁移不改变包名、终端签名、协议版本或现有本地数据标识。

## 验证

迁移前后核对仓库 ID、默认分支提交和可见性。工作副本直接使用组织远端，文档与开发入口直接指向新地址。历史链接由 GitHub 重定向，不在原命名空间重复建仓。
