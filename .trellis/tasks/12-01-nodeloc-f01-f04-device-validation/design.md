# Android 真机验收边界

## 设备和安装隔离

使用已连接的 vivo V2359A、Android 16/API 36 实体设备。序列号不写入报告。
设备已有正式包 com.github.lingyan000.fluxdo 和旧测试包 com.buzhidao10068.fluxdo.ci。
候选版采用独立 applicationId com.buzhidao10068.fluxdo.nodeloc.validation，默认正式启动入口和真实 NodeLoc 服务，避免覆盖现有应用数据。
只通过本地 Gradle init 脚本修改测试包标识、禁用不匹配包名的 Google Services 生成任务；不启用 Windows 专用验证开关，不修改产品源码。
此构建的结论限定为独立包名 debug 候选版；正式签名包及原位升级须另行验证。

## 证据和范围

本地 build/android-device-validation 保存构建日志、APK 摘要、应用专属日志、截图和 UI 层次。
执行匿名目录加载、搜索、空结果、刷新、翻页、后台恢复、关闭与旧深链验证。
只读取测试应用公开目录 UI，不打开既有应用中的用户内容。若需要改变整机网络设置，记录原状态并恢复。
F02 已登录边界、真实 204/业务错误、历史任务升级恢复缺少条件时记录未执行，不制造服务端写操作或复用日常凭据。

## 改动边界

只新增忽略目录中的本地构建辅助与验证记录；README 保留此前声明。
若发现产品缺陷，先定位并说明，再按对应规范修复和验证。
