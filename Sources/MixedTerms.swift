// Small independent groups of terms used only to rank existing full-span readings.
// They never create a replacement from a different pronunciation.
enum MixedTerms {
    private static let vocabulary: [String:Set<String>] = {
        var result = [String:Set<String>]()
        func group(_ terms:String, _ actions:String) {
            let words = Set(actions.split(separator:" ").map(String.init))
            for term in terms.split(separator:" ") { result[term.lowercased()] = words }
        }
        // 编程语言
        group("Python Julia MATLAB Mathematica R Java JavaScript TypeScript Go Rust",
              "学一下 试试 改用 换成 切换到 还是用 直接用 主要用 用的是 怎么写 怎么跑 写代码 写个函数 写个脚本 实现一下 重写一遍 跑一下 调试一下 能不能用 支不支持")
        // 科学计算
        group("NumPy SciPy pandas SymPy PyTorch JAX TensorFlow",
              "安装 装一下 导入 调用 升级 更新 卸载 重装 改用 换成 直接用 试试 怎么装 怎么用 装好了吗 装不上 导入失败 报错了 能用吗 支持吗")
        // 文档编辑
        group("Word WPS Pages",
              "打开 关掉 启动 直接用 还是用 换成 复制到 粘贴到 导入到 转成 导出为 怎么用 改格式 调行距 插图片 插表格 加页码 加批注 改一下 排一下版 打不开 保存不了")
        // 论文排版
        group("LaTeX TeX Overleaf",
              "试试 改用 直接用 还是用 用的是 换成 转成 复制到 粘贴到 怎么写 怎么排 写论文 写公式 插图 插表格 排版 编译 编译一下 重新编译 编译失败 报错了")
        // 电子表格
        group("Excel Numbers",
              "打开 关掉 直接用 试着用 换成 复制到 粘贴到 导入到 导出到 转成 怎么用 怎么算 写公式 拉公式 做表格 做统计 筛选数据 排个序 求平均值 算一下 做个图 打不开")
        // 数据绘图
        group("Matplotlib Seaborn Plotly Origin",
              "使用 试试 直接用 改用 换成 还是用 怎么画 画一下 画个图 重新画 画折线图 画散点图 画柱状图 画直方图 加图例 改配色 调字号 调坐标轴 导出图片 保存图片")
        // 会议沟通
        group("Zoom Teams Meet Webex",
              "打开 启动 登录 退出 关掉 更新 切换到 直接用 还是用 改用 约个会 开个会 开会 开视频 进会议 共享屏幕 开麦克风 关麦克风 开摄像头 发个链接 连不上 进不去")
        // 网页浏览
        group("Chrome Safari Firefox Edge",
              "打开 关掉 退出 重启 更新 升级 换成 切换到 改用 试试 直接用 复制到 粘贴到 设为默认 清缓存 清除历史 开新窗口 恢复标签 刷新一下 打不开 卡住了")
        // 设备连接
        group("Mac MacBook iPad iPhone",
              "打开 关掉 重启 更新 升级 连接 连上 断开连接 切换到 换成 传到 发到 复制到 同步到 备份到 保存到 导入到 下载到 直接用 连不上 开不了机 充不上电")
        // 代码托管
        group("GitHub GitLab Gitee",
              "打开 登录 退出 访问 切换到 上传到 推送到 提交到 同步到 发布到 备份到 放到 传到 发到 迁移到 搜一下 找一下 建个仓库 提个问题 看源码 打不开 连不上")
        return result
    }()

    static func rank(_ choices:[String], after:String?, before:String?) -> String? {
        guard choices.count > 1 else { return nil }
        for neighbor in [after,before] {
            guard let key = neighbor?.lowercased(), let words = vocabulary[key] else { continue }
            if let found = choices.first(where:words.contains) { return found }
        }
        return nil
    }
}
