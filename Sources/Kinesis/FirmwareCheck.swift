import Foundation
import KinesisCore

// Metadata queries only. See Packaging/LICENSE-band-core (896kb).
enum FirmwareCheck {
    enum Result: Equatable, Sendable {
        case idle, checking, noSession, unavailable, failure(String), offers([String], partial: Bool)
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask,
                        willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                        completionHandler: @escaping @Sendable (URLRequest?) -> Void) { completionHandler(nil) }
    }

    static func request(unified: Bool, alternate: Bool, serial: String, version: String, token: String) throws -> URLRequest {
        let url = alternate ? "https://ar.graph.meta.com/graphql" : "https://ar-genai.graph.meta.com/graphql"
        let name = unified ? "FetchConstellationUpdates" : "FetchSystemUpdates"
        let id = unified ? "155904535318377635033579516369" : "29744781653741296994778085945"
        let item: [String: Any]
        if unified {
            item = ["device_type": "ota.ceres.user", "device_serial": serial,
                    "device_ota_session_id": UUID().uuidString, "device_firmware_version": version,
                    "device_feature_list": [], "device_artifact_list": [], "device_firmware_full_update_only": true,
                    "device_firmware_rollout_token": NSNull(), "device_manage_mode": NSNull(),
                    "constellation_device_type": NSNull(), "constellation_device_firmware_version": NSNull(),
                    "constellation_device_serial": NSNull(), "supports_firmware_manifest_v1": true]
        } else {
            item = ["custom_ota_fetch_type": "CERES_USER_INSIGHTS_NO_DEVICE_IDENTITY", "full_update_only": true,
                    "device_serial_number": serial, "device_type": "ota.ceres_p1.user", "fw_version": version]
        }
        let key = unified ? "constellation_updates_request_info" : "topology_fetch_update_info"
        let variables = try JSONSerialization.data(withJSONObject: ["fetch_request": [key: [item]]])
        var req = URLRequest(url: URL(string: url)!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("OAuth " + token, forHTTPHeaderField: "Authorization")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.setValue(name, forHTTPHeaderField: "X-FB-Friendly-Name")
        req.httpBody = MetaAuth.urlForm(fields: [("method", "post"), ("pretty","false"), ("format","json"),
            ("server_timestamps","true"), ("locale","en_US"), ("purpose","fetch"),
            ("fb_api_req_friendly_name", name), ("client_doc_id", id),
            ("variables",String(decoding: variables, as: UTF8.self))])
        return req
    }

    // Never retain a URL, token or server error message.
    static func parse(_ data: Data, status: Int, serial: String) -> Result {
        guard status == 200 else { return .failure("HTTP \(status)") }
        let text = String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let body = text.hasPrefix("for (;;);") ? String(text.dropFirst(9)) : text
        guard let json = try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any] else { return .failure("JSON") }
        if let error = json["error"] as? [String: Any] ?? (json["errors"] as? [[String: Any]])?.first {
            return .failure("Meta " + ((error["code"] as? NSNumber)?.stringValue ?? "API"))
        }
        guard let data = json["data"] as? [String: Any] else { return .failure("API") }
        var versions = Set<String>()
        var malformed = false
        func visit(_ object: Any) {
            if let list = object as? [Any] { list.forEach(visit); return }
            guard let map = object as? [String: Any] else { return }
            if let id = (map["device_serial"] ?? map["device_serial_number"]) as? String, id != serial {
                malformed = true
                return
            }
            if let file = map["file_uri"] as? String, !file.isEmpty {
                let target = map["target_version"] as? String ?? (map["target_version"] as? NSNumber)?.stringValue
                guard let target, UInt64(target) != nil else { malformed = true; return }
                versions.insert(target)
            }
            map.values.forEach(visit)
        }
        visit(data)
        if versions.isEmpty {
            let legacy = data["xar_fetch_constellation_system_updates"] as? [String: Any]
            let unified = data["xar_constellation_updates"] as? [String: Any]
            guard !malformed, legacy?["fetch_update_info_list"] is [Any] ||
                    unified?["constellation_updates_response_info"] is [Any] else { return .failure("API") }
        }
        return .offers(versions.sorted(), partial: malformed)
    }

    static func check(_ device: FirmwareDevice, session: MetaSession) async -> Result {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForResource = 20
        let client = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        var versions = Set<String>(), failures = Set<String>()
        for alternate in [false, true] {
            for unified in [false, true] {
                guard !Task.isCancelled else { return .idle }
                do {
                    let req = try request(unified: unified, alternate: alternate, serial: device.serial,
                                          version: device.software, token: session.accessToken)
                    let (bytes, response) = try await client.data(for: req)
                    switch parse(bytes, status: (response as? HTTPURLResponse)?.statusCode ?? 0, serial: device.serial) {
                    case .offers(let list, let partial):
                        versions.formUnion(list)
                        if partial { failures.insert("API") }
                    case .failure(let code): failures.insert(code)
                    default: break
                    }
                } catch { failures.insert("URL \((error as NSError).code)") }
            }
        }
        if versions.isEmpty && !failures.isEmpty { return .failure(failures.sorted().joined(separator: ", ")) }
        return .offers(versions.sorted { $0.compare($1, options: .numeric) == .orderedDescending }, partial: !failures.isEmpty)
    }
}

// Only after the user confirms staging. The opaque, band-specific envelope stays in memory.
extension FirmwareCheck {
    static func envelope(_ bytes: Data) throws -> Data {
        let text = String(decoding: bytes, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        let payload = text.hasPrefix("for (;;);") ? String(text.dropFirst(9)) : text
        guard let json = try JSONSerialization.jsonObject(with: Data(payload.utf8)) as? [String: Any],
              json["error"] == nil, (json["errors"] as? [Any] ?? []).isEmpty,
              let data = json["data"] as? [String: Any],
              let info = data["xar_fetch_encrypted_kek_info_by_kek_id"] as? [String: Any],
              info["encryption_algo"] as? String == "AES_128",
              let encoded = info["encrypted_kek"] as? String,
              let blob = Data(base64Encoded: encoded), (16...512).contains(blob.count) else {
            throw KinesisError(message: "No band envelope")
        }
        return blob
    }

    static func updateKey(for device: FirmwareDevice, session: MetaSession) async throws -> Data {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        let client = URLSession(configuration: config, delegate: NoRedirects(), delegateQueue: nil)
        defer { client.invalidateAndCancel() }
        let variables = try JSONSerialization.data(withJSONObject: [
            "request": ["device_serial_number": device.serial, "kek_id": 20] as [String: Any]])
        let name = "FetchEncryptedKEKInfoByKEKId"
        for alternate in [false, true] {
            try Task.checkCancellation()
            var req = try request(unified: true, alternate: alternate, serial: device.serial,
                                  version: device.software, token: session.accessToken)
            req.setValue(name, forHTTPHeaderField: "X-FB-Friendly-Name")
            req.httpBody = MetaAuth.urlForm(fields: [("method","post"), ("format","json"),
                ("fb_api_req_friendly_name",name), ("client_doc_id","313699925716490204858433749875"),
                ("variables", String(decoding: variables, as: UTF8.self))])
            if let (data, response) = try? await client.data(for: req),
               (response as? HTTPURLResponse)?.statusCode == 200, let blob = try? envelope(data) { return blob }
        }
        throw KinesisError(message: "Update key unavailable")
    }
}
