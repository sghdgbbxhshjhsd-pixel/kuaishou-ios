# 快手原型

第三方快手客户端（个人使用）：游客/登录态请求快手网页接口，
hxfalcon 签名与 kww/kwfv1 本地生成，SwiftUI 全屏刷视频。

当前版本 v0.7.0（build 9）：直播/消息/弹幕/图集/稍后再看/标签屏蔽/界面模式/环境光/秒开缓存；上一版 v0.6.0：修「我的」页空白（本人 eid 改走
GraphQL userInfoQuery，profile/get 递归解析兜底），界面按 DouDuo
默认模式深度重构（顶栏频道、玻璃胶囊操作栏、左下信息区、纯文字
底部标签栏、评论抽屉、作者/搜索/我的页）。

## 许可与致谢

本项目基于 [DouDuo](https://github.com/81199000/DouDuo)（第三方抖音客户端）
的界面结构与通用组件修改，改编组件包括：图片缓存（CachedAsyncImage）、
主题指标与液态玻璃圆钮/胶囊（Theme.swift）、右侧操作栏胶囊
（DYRailCapsule）、关注角标（DYAuthorFollowMark）、可展开文案
（DYExpandableTitle）、用户页头与视频网格（DYUserHeader / DYGrid）、
搜索页签与用户行（DYSearchTabBar / DYSearchUserRow）。DouDuo 以
GPL-3.0 许可发布，本项目同样以 **GPL-3.0** 发布（见 LICENSE），
保留原版权声明：Copyright (C) DouDuo contributors。

与快手、字节跳动无关，仅供学习研究。第三方客户端有账号封控风险。
