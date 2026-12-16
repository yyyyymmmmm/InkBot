# iPhone 任务页

首页按计划分为已开启、已暂停、已结束。每个计划只出现一次。周期任务的成功运行记录属于详情，终止计划才属于已结束。待处理和运行中的计划置顶，其余按下次执行时间排序。暂停和结束状态优先于旧运行标记。

首页仅显示网关实际返回的定时计划。待办、目标和看板可从更多菜单进入。加号提供新建计划及当前网关返回的模板。首页仅在当前范围没有任何计划时显示模板。模板提交仍走现有编辑或会话创建流程。

点击先查看详情，通过编辑进入原有编辑器。沿用 InkBot 导航、主题、字号、分组卡片及原生菜单。列表以图标表达状态，详情以时钟、纸飞机和正文图标表达执行时间、发送位置和指令，保留 VoiceOver 标签及可选文本。大字号时纵向排列。

图标复用项目资源。明确匹配的产品名使用 ConnectorLogos 本地品牌资源，其来源见 docs/third-party/connector-logos.md。普通任务按任务名称使用 SF Symbols。未知任务使用 clock，脚本任务使用 terminal。用户手动设置的表情保留。发送渠道和提示词不用于推断品牌。

结果页读取真实运行会话首轮的助手回复。后续追问通过回到会话查看。脚本结果使用现有文件阅读器。运行记录中的状态仅取自实际记录或准确对应的任务运行状态。缺失数据不补造结果或成功状态。

浅深色实测截图位于工作区 InkBot-任务提案/实测，使用模拟器演示网关，不含真实用户数据。

参考设计
- https://support.apple.com/zh-cn/guide/shortcuts/apd95fa97c85/ios
- https://help.openai.com/en/articles/10291617-scheduled-tasks-in-chatgpt
- https://developer.apple.com/design/human-interface-guidelines/segmented-controls
