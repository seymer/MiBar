import Foundation

/// 统一配置中心页面导航路由枚举。
enum ConfigurationPage: Hashable {
    /// 统一已连接设备列表
    case list
    /// 米家扫码与选择导入
    case scanImport
    /// 挂灯 1S 参数详情与移除
    case lightDetail
    /// 按型号动态展示的专属设置（渐变时间、上电状态、专注模式、lamp22 vendor 能力等）
    case lightCapabilities
    /// 菜单栏显示与外观（图标样式、开灯配色、温湿度摘要格式、延时倒计时）
    case menuBarPreferences
    /// 台灯使用统计（近 7 天开灯时长与常用模式）
    case usageStatistics
    /// 诊断面板（当前设备摘要、最近 miIO 请求与复制诊断信息）
    case diagnostics
    /// 温湿度计参数详情与移除
    case thermometerDetail(mac: String)
}
