# PiliPlus-YC

我个人自用的 [PiliPlus](https://github.com/bggRGjQaUbCoE/PiliPlus)（B 站第三方客户端），主要在 Linux 上用，用着挺好。通用功能和安装包请看上游。

在上游基础上加了：

- CDN 自动择优：测一次速后一直沿用，播放卡顿时重测，有更快的节点就从当前进度切过去
- 左右声道均衡：自动识别一侧明显偏小的视频并补偿，也可手动开关；Linux 另有音频降噪
- 炸麦抑制：只用没录爆的一侧声道，并柔化刺耳的部分（在播放页按视频开启）
- 首页推荐每次刷新按窗口大小取约 3/4 屏的视频
- 修复刚发出的评论显示成无名用户
- Linux：修复播放时崩溃，恢复视频硬件渲染，减少视频帧对界面和弹幕的拖慢

已经合并的上游 PR：

- [#2476](https://github.com/bggRGjQaUbCoE/PiliPlus/pull/2476) 弹幕合并改为 15 秒一组，按发送人数计数
- [#3414](https://github.com/bggRGjQaUbCoE/PiliPlus/pull/3414) 播放地址过期后自动重新获取
- [#3540](https://github.com/bggRGjQaUbCoE/PiliPlus/pull/3540) 评论去重
- [#3543](https://github.com/bggRGjQaUbCoE/PiliPlus/pull/3543) 倍速快捷键 Shift+3 / Shift+4
- [#3564](https://github.com/bggRGjQaUbCoE/PiliPlus/pull/3564) 播放页标签按关键词过滤

另外合入了 [media-kit#1466](https://github.com/media-kit/media-kit/pull/1466)，见 [third_party](third_party/README.md)。

感谢 PiliPlus、[PiliPalaX](https://github.com/orz12/PiliPalaX)、[pilipala](https://github.com/guozhigq/pilipala) 和以上 PR 的作者。许可证同上游，[GPL-3.0](LICENSE)。
