import Foundation

public struct ReaderService {
    public static let snapshotModeLabel = "non_transactional_snapshot"

    private struct SpaceSchemaDetail {
        let id: String
        let name: String
        let categories: [CategoryInfo]
    }

    private struct RawEntity: Equatable {
        let id: String
        let type: String
        let title: String
        let status: String
        let phase: String
        let values: [String: JSONValue]
        let created: String?
        let updated: String?

        func contentFingerprint() -> String {
            let payload: [String: JSONValue] = [
                "id": .string(id),
                "type": .string(type),
                "title": .string(title),
                "status": .string(status),
                "phase": .string(phase),
                "values": .object(values),
                "created": created.map(JSONValue.string) ?? .null,
                "updated": updated.map(JSONValue.string) ?? .null
            ]
            return sha256Hex(JSONValue.object(payload).canonicalJSONString())
        }

        func canonicalForAggregate() -> JSONValue {
            .object([
                "id": .string(id),
                "type": .string(type),
                "title": .string(title),
                "status": .string(status),
                "phase": .string(phase),
                "values": .object(values),
                "created": created.map(JSONValue.string) ?? .null,
                "updated": updated.map(JSONValue.string) ?? .null
            ])
        }
    }

    private struct ScanSnapshot {
        let total: Int
        let pagesFetched: Int
        let entities: [RawEntity]
        let fingerprint: String
    }

    public static func makeObservedAt(overrideClock: String?) -> String {
        if let overrideClock, !overrideClock.isEmpty {
            return overrideClock
        }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        return formatter.string(from: Date())
    }

    public static func sourceInstanceLabel(client: SpacesMCPClient) -> String {
        let ver = client.serverInfo?.version ?? "unknown"
        return "spaces-mcp/\(ver)/\(client.sourceInstanceId)"
    }

    // MARK: - List Allowed Categories

    public static func listCategories(
        client: SpacesMCPClient,
        allowedPairs: [SpaceCategoryPair],
        observedAt: String
    ) throws -> CategoriesResult {
        guard !allowedPairs.isEmpty else {
            throw BridgeError(
                code: .accessDenied,
                message: "未显式授权任何分类（请使用 --allow <space_id>:<category_key>）"
            )
        }

        let allowedSet = Set(allowedPairs)
        let allowedSpaceIds = Array(Set(allowedPairs.map(\.spaceId))).sorted()

        let rootSchema = try fetchRootSpaces(client: client)
        guard !rootSchema.isEmpty else {
            throw BridgeError(code: .emptyStore, message: "空库：当前隔离数据源中没有任何空间")
        }

        var visibleCategories: [CategoryInfo] = []
        for spaceId in allowedSpaceIds {
            guard let detail = try fetchSpaceSchema(
                client: client,
                spaceId: spaceId,
                rootSpaces: rootSchema
            ) else {
                continue
            }
            for cat in detail.categories {
                if allowedSet.contains(SpaceCategoryPair(spaceId: detail.id, categoryKey: cat.categoryKey)) {
                    visibleCategories.append(cat)
                }
            }
        }

        return CategoriesResult(
            snapshotMode: snapshotModeLabel,
            sourceInstance: sourceInstanceLabel(client: client),
            observedAt: observedAt,
            categories: visibleCategories,
            auditLog: client.auditLog
        )
    }

    // MARK: - Preview Category with Paging & Double-Scan Fingerprint Verification

    public static func previewCategory(
        client: SpacesMCPClient,
        spaceId: String,
        categoryKey: String,
        allowedPairs: [SpaceCategoryPair],
        allowedFields: [String]?,
        pageSize: Int,
        requestedPage: Int?,
        observedAt: String
    ) throws -> PreviewResult {
        guard pageSize >= 1 && pageSize <= 200 else {
            throw BridgeError(code: .invalidArguments, message: "--page-size 必须在 1 到 200 之间")
        }
        if let requestedPage, requestedPage < 1 {
            throw BridgeError(code: .invalidArguments, message: "--page 必须大于等于 1")
        }

        let targetPair = SpaceCategoryPair(spaceId: spaceId, categoryKey: categoryKey)
        guard allowedPairs.contains(targetPair) else {
            throw BridgeError(
                code: .accessDenied,
                message: "拒绝访问未授权分类 \(spaceId):\(categoryKey)（请通过 --allow 显式授权）"
            )
        }

        let rootSpaces = try fetchRootSpaces(client: client)
        guard !rootSpaces.isEmpty else {
            throw BridgeError(code: .emptyStore, message: "空库：当前隔离数据源中没有任何空间")
        }

        guard let spaceDetail = try fetchSpaceSchema(
            client: client,
            spaceId: spaceId,
            rootSpaces: rootSpaces
        ) else {
            throw BridgeError(code: .notFound, message: "未找到空间「\(spaceId)」")
        }

        guard let categoryInfo = spaceDetail.categories.first(where: { $0.categoryKey == categoryKey }) else {
            throw BridgeError(code: .notFound, message: "空间「\(spaceId)」中不存在分类「\(categoryKey)」")
        }

        let schemaPropKeys = categoryInfo.props.map(\.key)
        let permittedFields = resolvePermittedFields(schemaPropKeys: schemaPropKeys, requested: allowedFields)

        // Round 1 + at most 1 retry round (max 2 consecutive rounds)
        var verifiedSnapshot: ScanSnapshot?
        var roundsUsed = 0

        for round in 1...2 {
            roundsUsed = round
            let first = try scanAllPages(
                client: client,
                spaceId: spaceId,
                categoryKey: categoryKey,
                pageSize: pageSize
            )
            let second = try scanAllPages(
                client: client,
                spaceId: spaceId,
                categoryKey: categoryKey,
                pageSize: pageSize
            )
            if let s1 = first, let s2 = second,
               s1.total == s2.total,
               s1.fingerprint == s2.fingerprint {
                verifiedSnapshot = s2
                break
            }
        }

        guard let snapshot = verifiedSnapshot else {
            throw BridgeError(
                code: .snapshotUnstable,
                message: "快照不稳定：连续两轮完整复扫内容指纹或页内外身份不一致，已中止且未发布结果"
            )
        }

        let sourceInstance = sourceInstanceLabel(client: client)
        let projectedAll = snapshot.entities.map { raw in
            projectEntity(
                raw: raw,
                sourceInstance: sourceInstance,
                spaceId: spaceId,
                categoryKey: categoryKey,
                permittedFields: permittedFields,
                observedAt: observedAt
            )
        }

        let totalPages = max(1, (snapshot.total + pageSize - 1) / pageSize)
        let visibleEntities: [EntityRecord]
        if let page = requestedPage {
            let start = (page - 1) * pageSize
            if start >= projectedAll.count {
                visibleEntities = []
            } else {
                let end = min(start + pageSize, projectedAll.count)
                visibleEntities = Array(projectedAll[start..<end])
            }
        } else {
            visibleEntities = projectedAll
        }

        return PreviewResult(
            snapshotMode: snapshotModeLabel,
            sourceInstance: sourceInstance,
            spaceId: spaceDetail.id,
            spaceName: spaceDetail.name,
            categoryKey: categoryInfo.categoryKey,
            categoryName: categoryInfo.categoryName,
            permittedFields: permittedFields,
            total: snapshot.total,
            pageSize: pageSize,
            pagesFetched: snapshot.pagesFetched,
            page: requestedPage,
            totalPages: totalPages,
            verificationRounds: roundsUsed,
            contentFingerprint: snapshot.fingerprint,
            observedAt: observedAt,
            entities: visibleEntities,
            auditLog: client.auditLog
        )
    }

    // MARK: - Lookup Single Entity by ID with Double-Scan Verification

    public static func lookupEntity(
        client: SpacesMCPClient,
        spaceId: String,
        categoryKey: String,
        entityId: String,
        allowedPairs: [SpaceCategoryPair],
        allowedFields: [String]?,
        observedAt: String
    ) throws -> LookupResult {
        guard !entityId.isEmpty else {
            throw BridgeError(code: .invalidArguments, message: "必须提供条目 ID (--id)")
        }

        let targetPair = SpaceCategoryPair(spaceId: spaceId, categoryKey: categoryKey)
        guard allowedPairs.contains(targetPair) else {
            throw BridgeError(
                code: .accessDenied,
                message: "拒绝访问未授权分类 \(spaceId):\(categoryKey)（请通过 --allow 显式授权）"
            )
        }

        let rootSpaces = try fetchRootSpaces(client: client)
        guard !rootSpaces.isEmpty else {
            throw BridgeError(code: .emptyStore, message: "空库：当前隔离数据源中没有任何空间")
        }

        guard let spaceDetail = try fetchSpaceSchema(
            client: client,
            spaceId: spaceId,
            rootSpaces: rootSpaces
        ) else {
            throw BridgeError(code: .notFound, message: "未找到空间「\(spaceId)」")
        }

        guard let categoryInfo = spaceDetail.categories.first(where: { $0.categoryKey == categoryKey }) else {
            throw BridgeError(code: .notFound, message: "空间「\(spaceId)」中不存在分类「\(categoryKey)」")
        }

        let schemaPropKeys = categoryInfo.props.map(\.key)
        let permittedFields = resolvePermittedFields(schemaPropKeys: schemaPropKeys, requested: allowedFields)

        var verifiedRaw: RawEntity?
        var roundsUsed = 0

        for round in 1...2 {
            roundsUsed = round
            let first = try fetchEntityById(client: client, spaceId: spaceId, categoryKey: categoryKey, entityId: entityId)
            let second = try fetchEntityById(client: client, spaceId: spaceId, categoryKey: categoryKey, entityId: entityId)
            if first.id == second.id && first.contentFingerprint() == second.contentFingerprint() {
                verifiedRaw = second
                break
            }
        }

        guard let raw = verifiedRaw else {
            throw BridgeError(
                code: .snapshotUnstable,
                message: "条目回查快照不稳定：连续两轮复扫内容指纹不一致，已中止且未发布结果"
            )
        }

        let sourceInstance = sourceInstanceLabel(client: client)
        let entity = projectEntity(
            raw: raw,
            sourceInstance: sourceInstance,
            spaceId: spaceId,
            categoryKey: categoryKey,
            permittedFields: permittedFields,
            observedAt: observedAt
        )

        return LookupResult(
            snapshotMode: snapshotModeLabel,
            sourceInstance: sourceInstance,
            spaceId: spaceDetail.id,
            spaceName: spaceDetail.name,
            categoryKey: categoryInfo.categoryKey,
            categoryName: categoryInfo.categoryName,
            permittedFields: permittedFields,
            verificationRounds: roundsUsed,
            observedAt: observedAt,
            entity: entity,
            auditLog: client.auditLog
        )
    }

    // MARK: - Internal Helpers

    private enum RootSpaceEntry {
        case summary(id: String, name: String)
        case full(SpaceSchemaDetail)

        var id: String {
            switch self {
            case .summary(let id, _): return id
            case .full(let d): return d.id
            }
        }
    }

    private static func fetchRootSpaces(client: SpacesMCPClient) throws -> [RootSpaceEntry] {
        let resp = try client.callReadOnlyTool(name: "schema", arguments: [:])
        guard let root = resp.structuredContent?.objectValue else {
            throw BridgeError(code: .backendError, message: "schema 响应缺少结构化内容")
        }

        // Case A: multi-space or empty-store response has "spaces": [...]
        if let spacesArr = root["spaces"]?.arrayValue {
            var entries: [RootSpaceEntry] = []
            for item in spacesArr {
                if let obj = item.objectValue,
                   let id = obj["id"]?.stringValue {
                    let name = obj["name"]?.stringValue ?? id
                    entries.append(.summary(id: id, name: name))
                }
            }
            return entries
        }

        // Case B: single-space response returns space detail directly with "id" & "types"
        if root["id"]?.stringValue != nil && root["types"]?.arrayValue != nil {
            let detail = try parseSpaceSchemaDetail(root)
            return [.full(detail)]
        }

        throw BridgeError(code: .backendError, message: "无法解析 schema 响应结构")
    }

    private static func fetchSpaceSchema(
        client: SpacesMCPClient,
        spaceId: String,
        rootSpaces: [RootSpaceEntry]
    ) throws -> SpaceSchemaDetail? {
        guard let matched = rootSpaces.first(where: { $0.id == spaceId }) else {
            return nil
        }
        if case .full(let detail) = matched {
            return detail
        }
        let resp = try client.callReadOnlyTool(name: "schema", arguments: ["space": .string(spaceId)])
        guard let obj = resp.structuredContent?.objectValue else {
            throw BridgeError(code: .backendError, message: "空间 schema 响应缺少结构化内容")
        }
        return try parseSpaceSchemaDetail(obj)
    }

    private static func parseSpaceSchemaDetail(_ obj: [String: JSONValue]) throws -> SpaceSchemaDetail {
        guard let spaceId = obj["id"]?.stringValue else {
            throw BridgeError(code: .backendError, message: "空间 schema 缺少 id")
        }
        let spaceName = obj["name"]?.stringValue ?? spaceId
        let typesArr = obj["types"]?.arrayValue ?? []

        var categories: [CategoryInfo] = []
        for item in typesArr {
            guard let tObj = item.objectValue,
                  let key = tObj["key"]?.stringValue else { continue }
            let name = tObj["name"]?.stringValue ?? key
            let count = tObj["count"]?.intValue ?? 0

            var props: [PropertyDefinition] = []
            for pItem in tObj["props"]?.arrayValue ?? [] {
                if let pObj = pItem.objectValue,
                   let pKey = pObj["key"]?.stringValue {
                    props.append(PropertyDefinition(
                        key: pKey,
                        name: pObj["name"]?.stringValue ?? pKey,
                        kind: pObj["kind"]?.stringValue ?? "text"
                    ))
                }
            }

            var statuses: [String] = []
            for fItem in tObj["flow"]?.arrayValue ?? [] {
                if let fObj = fItem.objectValue,
                   let sName = fObj["name"]?.stringValue {
                    statuses.append(sName)
                }
            }

            categories.append(CategoryInfo(
                spaceId: spaceId,
                spaceName: spaceName,
                categoryKey: key,
                categoryName: name,
                count: count,
                props: props,
                statuses: statuses
            ))
        }

        return SpaceSchemaDetail(id: spaceId, name: spaceName, categories: categories)
    }

    /// Scans all pages for a category using deterministic sort, checking total consistency
    /// and page-internal / cross-page entity identity. Returns nil if any inconsistency is detected.
    private static func scanAllPages(
        client: SpacesMCPClient,
        spaceId: String,
        categoryKey: String,
        pageSize: Int
    ) throws -> ScanSnapshot? {
        let fixedSort: JSONValue = .array([
            .object(["by": .string("created"), "desc": .bool(false)]),
            .object(["by": .string("title"), "desc": .bool(false)])
        ])

        var expectedTotal: Int?
        var collected: [RawEntity] = []
        var seenIds: Set<String> = []
        var offset = 0
        var pagesFetched = 0

        while true {
            let resp = try client.callReadOnlyTool(
                name: "query",
                arguments: [
                    "space": .string(spaceId),
                    "type": .string(categoryKey),
                    "sort": fixedSort,
                    "limit": .int(Int64(pageSize)),
                    "offset": .int(Int64(offset))
                ]
            )
            pagesFetched += 1

            guard let obj = resp.structuredContent?.objectValue,
                  let pageTotal = obj["total"]?.intValue,
                  let entitiesArr = obj["entities"]?.arrayValue else {
                throw BridgeError(code: .backendError, message: "分页查询响应缺少 total 或 entities")
            }

            if let expected = expectedTotal {
                if pageTotal != expected {
                    // Total mutated mid-scan!
                    return nil
                }
            } else {
                expectedTotal = pageTotal
            }

            if entitiesArr.isEmpty {
                break
            }

            var pageIds: Set<String> = []
            for item in entitiesArr {
                guard let raw = parseRawEntity(item) else {
                    throw BridgeError(code: .backendError, message: "条目数据缺少必需字段")
                }
                // Enforce category isolation
                if raw.type != categoryKey {
                    return nil
                }
                // Check page-internal and cross-page identity uniqueness
                if pageIds.contains(raw.id) || seenIds.contains(raw.id) {
                    return nil
                }
                pageIds.insert(raw.id)
                seenIds.insert(raw.id)
                collected.append(raw)
            }

            offset += entitiesArr.count
            if let expected = expectedTotal, offset >= expected {
                break
            }
            if entitiesArr.count < pageSize {
                break
            }
        }

        let finalTotal = expectedTotal ?? 0
        guard collected.count == finalTotal else {
            // Missing or extra entities at page boundary
            return nil
        }

        // Order-independent yet full-content aggregate fingerprint over all entities
        let sortedForHash = collected.sorted { $0.id < $1.id }
        let aggregatePayload: JSONValue = .object([
            "total": .int(Int64(finalTotal)),
            "entities": .array(sortedForHash.map { $0.canonicalForAggregate() })
        ])
        let fingerprint = sha256Hex(aggregatePayload.canonicalJSONString())

        return ScanSnapshot(
            total: finalTotal,
            pagesFetched: pagesFetched,
            entities: collected,
            fingerprint: fingerprint
        )
    }

    private static func fetchEntityById(
        client: SpacesMCPClient,
        spaceId: String,
        categoryKey: String,
        entityId: String
    ) throws -> RawEntity {
        let resp = try client.callReadOnlyTool(
            name: "query",
            arguments: [
                "space": .string(spaceId),
                "id": .string(entityId)
            ]
        )
        guard let obj = resp.structuredContent?.objectValue,
              let entitiesArr = obj["entities"]?.arrayValue,
              let first = entitiesArr.first,
              let raw = parseRawEntity(first) else {
            throw BridgeError(code: .notFound, message: "未找到条目「\(entityId)」")
        }

        // Strict identity & category isolation check: NEVER leak an entity from another category!
        guard raw.id == entityId else {
            throw BridgeError(
                code: .backendError,
                message: "回查返回的条目 ID 与请求不一致（请求 \(entityId)，返回 \(raw.id)）"
            )
        }
        guard raw.type == categoryKey else {
            throw BridgeError(
                code: .accessDenied,
                message: "拒绝访问：条目「\(entityId)」不属于已授权分类「\(categoryKey)」"
            )
        }
        return raw
    }

    private static func parseRawEntity(_ value: JSONValue) -> RawEntity? {
        guard let obj = value.objectValue,
              let id = obj["id"]?.stringValue,
              let type = obj["type"]?.stringValue,
              let title = obj["title"]?.stringValue else {
            return nil
        }
        let status = obj["status"]?.stringValue ?? ""
        let phase = obj["phase"]?.stringValue ?? ""
        let values = obj["values"]?.objectValue ?? [:]
        let created = obj["created"]?.stringValue
        let updated = obj["updated"]?.stringValue
        return RawEntity(
            id: id,
            type: type,
            title: title,
            status: status,
            phase: phase,
            values: values,
            created: created,
            updated: updated
        )
    }

    private static func resolvePermittedFields(schemaPropKeys: [String], requested: [String]?) -> [String] {
        guard let requested, !requested.isEmpty else {
            return schemaPropKeys
        }
        let schemaSet = Set(schemaPropKeys)
        return requested.filter { schemaSet.contains($0) }
    }

    private static func projectEntity(
        raw: RawEntity,
        sourceInstance: String,
        spaceId: String,
        categoryKey: String,
        permittedFields: [String],
        observedAt: String
    ) -> EntityRecord {
        let permittedSet = Set(permittedFields)
        var filteredValues: [String: JSONValue] = [:]
        for (k, v) in raw.values where permittedSet.contains(k) {
            filteredValues[k] = v
        }

        let prov = SourceProvenance(
            sourceInstance: sourceInstance,
            spaceId: spaceId,
            categoryKey: categoryKey,
            entityId: raw.id,
            fingerprint: raw.contentFingerprint(),
            observedAt: observedAt
        )

        return EntityRecord(
            id: raw.id,
            type: raw.type,
            title: raw.title,
            status: raw.status,
            phase: raw.phase,
            values: filteredValues,
            created: raw.created,
            updated: raw.updated,
            provenance: prov
        )
    }
}
