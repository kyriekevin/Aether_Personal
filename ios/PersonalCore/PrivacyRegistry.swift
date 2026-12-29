import Foundation

/// Single source of truth for EVERY SQLite table and file-backed store in Personal.
/// Any newly introduced SQLite table MUST be registered here before complete personal archive export
/// is permitted (AC3 completeness gate).
public enum PrivacyDataRegistry {
    public static let allModules: [PrivacyRegisteredModule] = [
        // MARK: Own personal SQLite tables
        PrivacyRegisteredModule(
            id: "captures",
            storageKind: .sqliteTable,
            displayName: "原始输入原文",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "你写下的原文与接收时间"
        ),
        PrivacyRegisteredModule(
            id: "events",
            storageKind: .sqliteTable,
            displayName: "时光事件",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "原文对应的时光条目与当前版本指针"
        ),
        PrivacyRegisteredModule(
            id: "event_versions",
            storageKind: .sqliteTable,
            displayName: "时间修正历史",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "历次发生时间修正与原时区记录"
        ),
        PrivacyRegisteredModule(
            id: "receipts",
            storageKind: .sqliteTable,
            displayName: "本地保存回执",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "断网保存回执与去重标识"
        ),
        PrivacyRegisteredModule(
            id: "local_results",
            storageKind: .sqliteTable,
            displayName: "本地结果",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "支出候选、咖啡杯数与承诺等本人本地结果"
        ),
        PrivacyRegisteredModule(
            id: "local_result_receipts",
            storageKind: .sqliteTable,
            displayName: "本地结果确认回执",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "本人确认本地结果的批次凭据"
        ),
        PrivacyRegisteredModule(
            id: "local_result_receipt_items",
            storageKind: .sqliteTable,
            displayName: "本地结果回执明细",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "回执与具体本地结果条目的对应关系"
        ),
        PrivacyRegisteredModule(
            id: "quick_coffee_logs",
            storageKind: .sqliteTable,
            displayName: "快捷咖啡记录",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "一键记咖啡的时间、杯数与咖啡因剂量"
        ),
        PrivacyRegisteredModule(
            id: "matters",
            storageKind: .sqliteTable,
            displayName: "跟进事项",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "由本人承诺升级的跟进事项与状态"
        ),
        PrivacyRegisteredModule(
            id: "matter_history",
            storageKind: .sqliteTable,
            displayName: "事项处理过程",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "事项等回复、稍后、完成或放弃的完整过程"
        ),
        PrivacyRegisteredModule(
            id: "spend_candidate_links",
            storageKind: .sqliteTable,
            displayName: "支出关联元数据",
            ownership: .ownPersonal,
            exportInclusion: .metadataOnly,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "仅保存本机候选与外部账源 ID 的关联状态，不含外来正文"
        ),
        PrivacyRegisteredModule(
            id: "saved_links",
            storageKind: .sqliteTable,
            displayName: "收藏链接",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "你主动分享保存的链接与来源名称"
        ),
        PrivacyRegisteredModule(
            id: "saved_link_excerpts",
            storageKind: .sqliteTable,
            displayName: "收藏摘录",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "你为收藏链接写下的摘录正文"
        ),
        PrivacyRegisteredModule(
            id: "saved_link_requests",
            storageKind: .sqliteTable,
            displayName: "收藏去重记录",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "分享导入的去重请求回执"
        ),
        PrivacyRegisteredModule(
            id: "screenshot_extractions",
            storageKind: .sqliteTable,
            displayName: "截图金额核对记录",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "截图识别并由你核对的金额与元数据"
        ),
        PrivacyRegisteredModule(
            id: "places",
            storageKind: .sqliteTable,
            displayName: "地点清单与到访记录",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "你标记的地点、城市、到访状态与离线摘录快照"
        ),
        PrivacyRegisteredModule(
            id: "photo_hidden_days",
            storageKind: .sqliteTable,
            displayName: "已隐藏的照片回顾日期",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "你主动隐藏每日代表照片的日期列表"
        ),
        PrivacyRegisteredModule(
            id: "entry_review_metadata",
            storageKind: .sqliteTable,
            displayName: "记录回顾可见性与精选标记",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "每条记录的仅自己看/可分享与精选/隐藏标记"
        ),
        PrivacyRegisteredModule(
            id: "today_pinned_cards",
            storageKind: .sqliteTable,
            displayName: "今日固定卡片布局",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "你自定义的今日固定卡片排序与隐藏状态"
        ),
        PrivacyRegisteredModule(
            id: "today_dismissed_matters",
            storageKind: .sqliteTable,
            displayName: "今日忽略展示记录",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "仅记录当天先不展示的事项标识，不改动原事项"
        ),
        PrivacyRegisteredModule(
            id: "today_on_this_day_settings",
            storageKind: .sqliteTable,
            displayName: "那年今日开关设置",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "是否显示低频「那年今日」卡片的本机偏好"
        ),
        PrivacyRegisteredModule(
            id: "today_on_this_day_mutes",
            storageKind: .sqliteTable,
            displayName: "那年今日屏蔽时间段",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "你设定的「那年今日」屏蔽日期区间"
        ),
        PrivacyRegisteredModule(
            id: "experiment_caffeine_free_days",
            storageKind: .sqliteTable,
            displayName: "明确无咖啡日记录",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "你主动登记的明确无咖啡/无咖啡因对照日期"
        ),
        PrivacyRegisteredModule(
            id: "experiment_coffee_evidence_links",
            storageKind: .sqliteTable,
            displayName: "咖啡来源判重关联元数据",
            ownership: .ownPersonal,
            exportInclusion: .metadataOnly,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "仅保存本机咖啡与外来饮食 ID 的关联状态，不含外来正文"
        ),
        PrivacyRegisteredModule(
            id: "device_repair_bindings",
            storageKind: .sqliteTable,
            displayName: "设备维修关联元数据",
            ownership: .ownPersonal,
            exportInclusion: .metadataOnly,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "仅保存本机维修事项与外来设备 ID 的关联状态，不含外来标题与正文"
        ),
        PrivacyRegisteredModule(
            id: "device_lifecycle_dates",
            storageKind: .sqliteTable,
            displayName: "设备启用与停用日期",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.importedSourcesAndCaches, .ownPersonalData, .allLocalData],
            ownershipNote: "你为已导入设备记录的纯当地启用与停用日期，随对应来源撤权或清除一并移除，不含外来正文"
        ),
        PrivacyRegisteredModule(
            id: "spend_ask_records",
            storageKind: .sqliteTable,
            displayName: "消费提问元数据",
            ownership: .ownPersonal,
            exportInclusion: .metadataOnly,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "仅保存你提出的问题、时间窗与状态元数据；个人导出严禁包含外部金额、商户标题与凭证，撤权或清除外来来源时立即清空所有金额与明细"
        ),
        PrivacyRegisteredModule(
            id: "personal_preferences",
            storageKind: .sqliteTable,
            displayName: "个人偏好",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "经你明确确认的个人偏好、适用范围与有效期；已忘记的偏好会立即彻底移除，严禁混入个人导出"
        ),
        PrivacyRegisteredModule(
            id: "preference_revisions",
            storageKind: .sqliteTable,
            displayName: "偏好修改记录",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "在用偏好的确认与修改记录；忘记偏好时随主记录一并清除"
        ),
        PrivacyRegisteredModule(
            id: "research_briefs",
            storageKind: .sqliteTable,
            displayName: "专题研究简报",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "由你选中的收藏摘录生成的专题研究简报主记录"
        ),
        PrivacyRegisteredModule(
            id: "research_brief_versions",
            storageKind: .sqliteTable,
            displayName: "专题简报版本历史",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "专题简报历次生成的版本快照，用于前后版本对比"
        ),
        PrivacyRegisteredModule(
            id: "research_brief_version_sources",
            storageKind: .sqliteTable,
            displayName: "专题简报来源版本记录",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "简报各版本绑定的收藏版本与指纹；关联收藏删除后已撤权条目不导出"
        ),
        PrivacyRegisteredModule(
            id: "research_brief_paragraphs",
            storageKind: .sqliteTable,
            displayName: "专题简报段落",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "带引用的简报段落；关联收藏删除后立即隐去且不导出已隐去段落"
        ),
        PrivacyRegisteredModule(
            id: "research_brief_citations",
            storageKind: .sqliteTable,
            displayName: "专题简报原文引用",
            ownership: .ownPersonal,
            exportInclusion: .included,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "指向选中收藏摘录精确区间的引用；已撤权引用已清除且不导出"
        ),
        PrivacyRegisteredModule(
            id: "paired_exchange_devices",
            storageKind: .sqliteTable,
            displayName: "已配对设备连接元数据",
            ownership: .ownPersonal,
            exportInclusion: .metadataOnly,
            deletionScopes: [.importedSourcesAndCaches, .ownPersonalData, .allLocalData],
            ownershipNote: "仅保存你授权配对的 Mac 名称、状态与断开时间；个人导出严禁包含配对密钥、核对码或外来条目内容"
        ),

        // MARK: Imported external read-only source copies
        PrivacyRegisteredModule(
            id: "space_sources",
            storageKind: .sqliteTable,
            displayName: "已导入 Persona 空间摘要",
            ownership: .importedSourceCopy,
            exportInclusion: .excluded,
            deletionScopes: [.importedSourcesAndCaches, .allLocalData],
            ownershipNote: "外来只读来源元数据，仅作本机查阅，不混入个人导出"
        ),
        PrivacyRegisteredModule(
            id: "space_entries",
            storageKind: .sqliteTable,
            displayName: "外来空间条目正文",
            ownership: .importedSourceCopy,
            exportInclusion: .excluded,
            deletionScopes: [.importedSourcesAndCaches, .allLocalData],
            ownershipNote: "原系统拥有的条目副本，严禁混入个人档案导出"
        ),
        PrivacyRegisteredModule(
            id: "space_search_index",
            storageKind: .sqliteTable,
            displayName: "外来空间搜索索引",
            ownership: .importedSourceCopy,
            exportInclusion: .excluded,
            deletionScopes: [.importedSourcesAndCaches, .allLocalData],
            ownershipNote: "外来条目的本机检索索引，随来源一并清除"
        ),

        // MARK: Derived local caches, pending queues & privacy control metadata
        PrivacyRegisteredModule(
            id: "note_parse_requests",
            storageKind: .sqliteTable,
            displayName: "单条原文解析请求缓存",
            ownership: .derivedLocalCacheAndPending,
            exportInclusion: .excluded,
            deletionScopes: [.importedSourcesAndCaches, .ownPersonalData, .allLocalData],
            ownershipNote: "单条解析协议状态与脱敏摘要缓存"
        ),
        PrivacyRegisteredModule(
            id: "note_parse_candidates",
            storageKind: .sqliteTable,
            displayName: "单条原文解析建议缓存",
            ownership: .derivedLocalCacheAndPending,
            exportInclusion: .excluded,
            deletionScopes: [.importedSourcesAndCaches, .ownPersonalData, .allLocalData],
            ownershipNote: "未确认或历史解析建议缓存，不作为正式个人档案导出"
        ),
        PrivacyRegisteredModule(
            id: "photo_recommendations",
            storageKind: .sqliteTable,
            displayName: "每日照片推荐缓存",
            ownership: .derivedLocalCacheAndPending,
            exportInclusion: .userOverridesOnly,
            deletionScopes: [.importedSourcesAndCaches, .ownPersonalData, .allLocalData],
            ownershipNote: "自动推荐为本机派生缓存；仅导出你手动替换的日期覆盖记录"
        ),
        PrivacyRegisteredModule(
            id: "spend_ask_source_refs",
            storageKind: .sqliteTable,
            displayName: "消费提问来源依赖索引",
            ownership: .derivedLocalCacheAndPending,
            exportInclusion: .excluded,
            deletionScopes: [.importedSourcesAndCaches, .ownPersonalData, .allLocalData],
            ownershipNote: "仅用于来源撤权或更新时立即令历史消费提问失效的本机依赖索引，不混入个人导出"
        ),
        PrivacyRegisteredModule(
            id: "preference_scope_index",
            storageKind: .sqliteTable,
            displayName: "个人偏好范围索引",
            ownership: .derivedLocalCacheAndPending,
            exportInclusion: .excluded,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "仅加速按范围筛选已确认偏好的本机派生索引，忘记时立即清除"
        ),
        PrivacyRegisteredModule(
            id: "preference_context_cache",
            storageKind: .sqliteTable,
            displayName: "偏好脱敏请求预览缓存",
            ownership: .derivedLocalCacheAndPending,
            exportInclusion: .excluded,
            deletionScopes: [.importedSourcesAndCaches, .ownPersonalData, .allLocalData],
            ownershipNote: "按范围组装的脱敏请求对比与本地预览缓存，修改或忘记偏好时立即清空"
        ),
        PrivacyRegisteredModule(
            id: "preference_suppressions",
            storageKind: .sqliteTable,
            displayName: "已忘记偏好防复活指纹",
            ownership: .derivedLocalCacheAndPending,
            exportInclusion: .excluded,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "仅存单向哈希指纹以阻止旧随手记重新复活已忘记偏好，不含明文偏好内容，不混入个人导出"
        ),
        PrivacyRegisteredModule(
            id: "paired_exchange_transfers",
            storageKind: .sqliteTable,
            displayName: "配对刷新批次与版本记录",
            ownership: .derivedLocalCacheAndPending,
            exportInclusion: .excluded,
            deletionScopes: [.importedSourcesAndCaches, .ownPersonalData, .allLocalData],
            ownershipNote: "仅用于防重复写入与阻止旧版覆盖新版的本机传输批次记录，不混入个人导出"
        ),
        PrivacyRegisteredModule(
            id: "privacy_meta",
            storageKind: .sqliteTable,
            displayName: "本机清除代次控制表",
            ownership: .derivedLocalCacheAndPending,
            exportInclusion: .excluded,
            deletionScopes: [],
            ownershipNote: "仅记录本机清除代次、来源版本代次、简报生成开关与配对刷新开关（paired_exchange_enabled），不含个人内容"
        ),

        // MARK: File-backed local storage
        PrivacyRegisteredModule(
            id: "screenshots_attachments",
            storageKind: .fileDirectory,
            displayName: "受保护截图附件目录",
            ownership: .ownPersonal,
            exportInclusion: .excluded,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "本机沙盒保存的受保护截图原图（JSON 档案仅导出核对元数据）"
        ),
        PrivacyRegisteredModule(
            id: "share_handoff_queue",
            storageKind: .fileDirectory,
            displayName: "分享扩展待处理任务与查重索引",
            ownership: .derivedLocalCacheAndPending,
            exportInclusion: .excluded,
            deletionScopes: [.ownPersonalData, .allLocalData],
            ownershipNote: "待导入的分享交接文件、拒收文件与查重索引"
        )
    ]

    public static let registeredSQLiteTableNames: Set<String> = Set(
        allModules
            .filter { $0.storageKind == .sqliteTable }
            .map(\.id)
    )

    public static func unregisteredTables(in discoveredTables: [String]) -> [String] {
        discoveredTables
            .filter { !$0.hasPrefix("sqlite_") && !registeredSQLiteTableNames.contains($0) }
            .sorted()
    }

    public static func unregisteredTablesErrorMessage(_ tables: [String]) -> String {
        "发现未登记的数据类型（\(tables.joined(separator: "、"))），禁止宣称完整导出"
    }

    public static func unregisteredTablesDeletionErrorMessage(_ tables: [String]) -> String {
        "发现未登记的数据类型（\(tables.joined(separator: "、"))），禁止宣称完整清除全部本机数据"
    }
}
