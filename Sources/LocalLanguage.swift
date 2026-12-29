// A small class-based bigram model for conversational and technical Chinese.
// Only boost readings present at the same spelling in the existing lexicons.
// The edge cache is context-free; scoring happens after each cache lookup.
enum LocalLanguage {
    enum Role: UInt8 {
        case other, subject, modifier, classifier, possessive, action, entity, property, number, time, quantity
    }
    private static let roles: [String:Role] = {
        var d = [String:Role]()
        func group(_ role:Role,_ s:String) {
            for t in s.split(separator:" ") { d[String(t)] = role }
        }
        group(.subject,"我 你 他 她 它 我们 你们 他们 同学 同事 朋友 老师 学生 大家 麻烦 请 帮我 请你")
        group(.modifier,"先 再 都 又 仍 还 就 只 刚 已 没 正 在 能 想 应 需要 应该 可能 可以")
        group(.modifier,"一定 不用 已经 正在 还是 没有 一直 马上 即将 刚刚 现在 继续 开始 记得 不要 必须 一起 准备 希望 注意")
        group(.modifier,"别")
        group(.possessive,"的 我的 你的 他的 她的 它的 我们的 你们的 这 那 将 每 各 有")
        group(.quantity,"这次 那次 这样 非常 很 特别 太 比较 真 更 有些 有点 有点儿 一点 一点儿 感觉 觉得 最")
        group(.number,"一 二 两 三 四 五 六 七 八 九 十 百 千 万 几 多少 半 零")
        group(.classifier,"个 种 本 件 份 层 次 页 行 遍 项 天 组 双 块 家 台 部 篇 颗")
        group(.classifier,"批 张 声 趟 支 样 封 点 条 座 段 套 瓶 杯 位 场 分 米 小时 公里")
        group(.classifier,"一个 这个 那个 几个 两个 每个 一份 这份 那份 一件 一张 一些")
        group(.time,"今天 明天 昨天 后天 前天 早上 上午 中午 下午 晚上 早晨 傍晚 凌晨 早些 晚些 稍后 一会儿 周末 星期 礼拜 周一 周二 周三 周四 周五 周六 周日 下周 下个月 明年 今年")
        group(.action,"做 去 走 来 过 说 问 看 接 听 找 买 卖 带 拿 换 回 查 试 读")
        group(.action,"写 发 收 叫 吃 喝 玩 坐 拍 开 关 租 定 订 约 忘 改 调 把 给")
        group(.action,"送 寄 帮 等 跑 选 用 转 丢 删 放 存 让 记 跟 见 拨 装 借 取")
        group(.action,"交 讲 接受 收到 送到 送达 发送 发给 传给 转发 处理 回答 回复 联系 告诉 讨论 解释 申请 上传 下载")
        group(.action,"打开 关闭 关上 开启 关掉 关机 开机 启动 结束 使用 安装 配置 重启 打印 调整 取消 替换 复制 粘贴 删除")
        group(.action,"确认 修改 保存 备份 更新 报销 领取 归还 打车 取件 迟到 吃饭 睡觉 休息 上班 下班 开会 出门 出去 回来")
        group(.action,"到达 回去 出发 参加 见面 订票 提交 检查 创建 完成 实现 添加 设置 选择 运行 执行 编译 翻译 总结 计算")
        group(.action,"比较 分析 研究 推导 验证 拟合 积分 求解 绘制 估计 展开 代入 证明 设计")
        group(.entity,"礼物 包裹 文件 表格 会议 地址 快递 密码 地方 姓名 时间 日期 手机 电脑 东西 事情 位置 天气 价格 快车")
        group(.entity,"公交 地铁 路口 车站 机场 餐厅 饭店 电梯 房间 门口 雨伞 钥匙 电话 消息 邮件 通知 论文 导师 计划 工作")
        group(.entity,"内容 资料 代码 程序 参数 项目 要求 问题 结果 材料 产品 软件 应用 任务 订单 信息 照片 图片 链接 屏幕")
        group(.entity,"硬盘 网络 系统 数据 模型 条件 公式 信号 质量 粒子 能量 速度 温度 误差 向量 矩阵 函数 曲线 图像 图表")
        group(.entity,"符号 课题 实验 报告 学校 公司 教室 办公室")
        group(.property,"方便 舒服 清楚 明白 安静 紧张 着急 开心 难过 简单 复杂 困难 合适 正确 准确 重要 便宜 漂亮")
        return d
    }()

    static func role(_ text:String)->Role { roles[text] ?? .other }

    // Back off to the lexical prior unless the left context supports the
    // word's role. The floors correspond to common phrases and characters
    // in the hand-ranked table. Never downweight a stronger dictionary hit.
    static func rank(_ first:Lexeme, in choices:[Lexeme], after role:Role) -> Lexeme {
        let preferred: Role
        switch role {
        case .subject,.modifier: preferred = .action
        case .action,.possessive,.classifier: preferred = .entity
        case .quantity: preferred = .property
        case .number: preferred = .classifier
        case .time: preferred = .action
        default: return first
        }
        let floor = role == .number ? 150_000 : 18_000
        guard first.weight < floor else { return first }
        for w in choices.prefix(5) {
            // Avoid constructing a spurious two-character word by boosting
            // an isolated syllable. Numeral + classifier is a closed class.
            guard w.text.utf8.count > 3 || role == .number,
                  let next = roles[w.text], next == preferred ||
                  (role == .subject && next == .modifier) ||
                  (role == .time && next == .number) else { continue }
            return Lexeme(text:w.text,weight:floor)
        }
        return first
    }
}
