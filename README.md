# 快手原型

第三方快手客户端（个人使用）：游客/登录态请求快手网页接口，
hxfalcon 签名与 kww/kwfv1 本地生成，SwiftUI 全屏刷视频。
部署目标 iOS 26.0（液态玻璃 glassEffect 直用）。

当前版本 v0.8.0（build 10）：界面一比一复刻 DouDuo 默认模式。
上一版 v0.7.0：直播/消息/弹幕/图集/稍后再看/标签屏蔽/界面模式/
环境光/秒开缓存。

## DouDuo 移植清单（v0.8）

整文件移植（`Sources/DouDuoPort/`，文件头保留版权，内联
"KS adaptation" 标记为快手适配点：accent 改快手橙 #FF5000、
UserDefaults 键改 ks_ 前缀、图片请求加快手 UA/Referer、
去掉 iOS 27.1/Duo 折叠屏分支）：

- DDTheme.swift（上游 Theme.swift 改名避冲突；DDTheme 指标 12/15/17/22/29、玻璃圆钮/胶囊、阴影）
- DYRailCapsule.swift（右侧栏：54 列宽 / 44 胶囊 / 27pt 图标 / 间距 9·12）
- DYLikeBurst.swift（双击爱心）、DYActionHUD.swift（轻提示胶囊）
- DYVideoFit.swift（铺满宽度/捏合判定）、PlayerGestureView.swift
  （UIKit 手势宿主：单击暂停/双击点赞/长按加速锁定/中部长按菜单/
  横滑快进/捏合/左缘返回）
- CachedAsyncImage.swift（内存+磁盘图片缓存、缩略图下采样）
- DYPhotoViewer.swift（原生看大图）、DYDanmakuEngine.swift（弹幕引擎）
- DYMoreBubble.swift（更多三列玻璃对话框）
- DYVideoOptionsPanel.swift（视频设置面板：铺满/静音/听书/连播/倍速）
- DYEdgeBack.swift（左缘右滑返回）、DYIslandRing.swift（灵动岛进度圈）
- DDAppearance.swift（外观跟随系统/亮/暗）

片段抽取 + 兼容垫片（`Sources/DouDuoShims.swift`，逐段标注来源）：
DYConceptMetrics/DYConceptMoreItem/DYSpeechBubble/DYRainbowCapsuleView
（DYConceptChrome）、DYFitCornerGlyph/DYTab（DouyinFeedView）、
DDRailProgress/DYBoostControl/DYHoldBoost（ShortVideoPlayer）、
DYDanmaku/DYDanmakuPolicy/DYDanmakuClock（DouyinExtras）、
DDSettingRow/DDSettingTint（DTVSupport/DYSettingsScreen）；其余为
抖音专属服务的本地替身（日志、Duo 硬件指标、官方表情库、私信图片
缓存、状态栏策略），接口同形、无假功能。

按 DouDuo 视觉指标重写的页面：播放页（分页 ScrollView + 玻璃栏 +
左下信息区）、评论半屏抽屉（0.62 档位 + 键盘联动）、作者/我的
（72 头像头、段选下划线、DYGrid 三列网格）、搜索、消息、直播、
设置行（29pt 定色图标块 + 绿色开关）。快手数据层
（FalconSigner/Weapon/Session/FeedClient/登录）未改动。

抖音专属、无快手接口的功能不做假按钮：私信转发协议、原生弹幕
（用真实评论滚动替代，发送走评论接口）、电视投屏、续火花、
离线下载均未移植；更多面板/视频设置里每一格都接真实动作。

## 许可与致谢

本项目基于 [DouDuo](https://github.com/81199000/DouDuo)（第三方
抖音客户端）的界面与组件修改，移植清单见上。DouDuo 以 GPL-3.0
许可发布，本项目同样以 **GPL-3.0** 发布（见 LICENSE），保留原
版权声明：Copyright (C) DouDuo contributors。

与快手、字节跳动无关，仅供学习研究。第三方客户端有账号封控风险。
