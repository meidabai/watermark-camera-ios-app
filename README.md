# 今日水印相机 · 苹果版（iOS）

真正的 iPhone 原生版，SwiftUI + AVFoundation，最低 iOS 16。功能界面照安卓版 v1.16 一模一样对齐（主界面、设置页、历史页、水印公式同源）。

## 功能

- 后置多摄虚拟相机：有超广角的 iPhone 默认 0.5× 广角，镜头药丸 0.5× / 1× / 长焦（按机型自动），双指缩放，点击对焦
- 前后翻转、闪光灯关/自动/开
- 照片比例：全屏 / 4:3 / 16:9 / 1:1（默认 4:3）
- 照片方向：自动 / 横屏照片 / 竖屏照片，界面锁竖屏
- 今日样式水印：大时间 + 黄竖线 + 日期 / 星期·天气 + 地点；另有简洁白卡、透明文字、深色卡片
- 水印位置左下/右下、大小 50%–160%、字体粗细、颜色色块 + 自定义颜色
- 定位自动地点（反查地名）、Open-Meteo 自动天气；地点/公司/备注/天气可手动填
- 导入相册照片加水印
- 成片存系统相册「今日水印相机」相册，应用内有历史照片和最近一张缩略图
- 免费、无广告、无注册；时间取手机真实时间

和安卓版的差别（如实说明）：

- iPhone 超广角是 0.5×，不是魅族的 0.6×；没有超广角的老 iPhone 只有 1×/2×，不假装广角
- 拍照声音由 iPhone 系统决定（静音开关、地区规则），应用不能强制播放或静音；设置里有安卓同款「无声拍照」开关，但可能不起作用
- 历史删除会连系统相册一起删，iOS 会弹窗让用户确认
- 字体是 iPhone 系统字体，和安卓字体字形略有差别，字号比例公式一致

## 怎么装到 iPhone（重要）

在 Releases 里下载 `watermark-camera-unsigned.ipa`。这是**未签名**安装包，iPhone 不能直接点开安装，必须先用自己的 Apple ID 自签：

- 有 Mac：Xcode 打开工程，登录自己的 Apple ID，选 Personal Team，连 iPhone 点运行（免费签名 7 天过期，到期再签一次）
- 没 Mac：用 AltStore / SideStore 等自签工具在电脑上签 IPA 后装到 iPhone（同样 7 天过期）
- 长期发给别人：Apple Developer Program（99 美元/年）+ TestFlight
- 不要用来路不明的「免签安装」「企业证书」：多半收费、掉签、还有安全风险

## 工程结构

- `WatermarkCamera/WatermarkCameraApp.swift` 入口
- `WatermarkCamera/ContentView.swift` 主界面 / 设置 / 历史
- `WatermarkCamera/CameraModel.swift` AVFoundation 会话、镜头、变焦、拍照
- `WatermarkCamera/WatermarkRenderer.swift` 水印绘制（预览与成片同款）
- `WatermarkCamera/Settings.swift` 设置项与持久化
- `WatermarkCamera/Services.swift` 定位天气、存相册、历史记录
- `WatermarkCamera/Info.plist` 权限说明（相机/定位/相册）

未在真机验证：云端无 Mac 无法编译运行。第一次在 Xcode 打开若有报错，把报错截图发回来修。
