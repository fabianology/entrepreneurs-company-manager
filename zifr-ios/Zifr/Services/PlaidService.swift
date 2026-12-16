import Foundation
import Supabase

class PlaidService {
    static let shared = PlaidService()
    private var client: SupabaseClient { SupabaseService.shared.client }

    struct LinkToken: Decodable {
        let value: String
        let isUpdateMode: Bool

        private enum CodingKeys: String, CodingKey { case link_token, mode }

        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            value = try values.decode(String.self, forKey: .link_token)
            let mode = try values.decodeIfPresent(String.self, forKey: .mode)
            guard mode == nil || mode == "create" || mode == "update" else {
                throw DecodingError.dataCorruptedError(forKey: .mode, in: values,
                    debugDescription: "Unsupported link session mode")
            }
            // Legacy responses cannot prove reconnect mode. The caller's mode
            // check must reject them for reconnect instead of skipping exchange.
            isUpdateMode = mode == "update"
        }
    }
    
    func createLinkToken(companyId: UUID, institutionId: UUID? = nil, redirectUri: String? = nil) async throws -> LinkToken {
        struct Request: Encodable { 
            let company_id: UUID 
            let institution_id: UUID?
            let redirect_uri: String?
        }
        
        let payload = try JSONEncoder().encode(Request(company_id: companyId, institution_id: institutionId, redirect_uri: redirectUri))
        let session = try await client.auth.session
        let options = FunctionInvokeOptions(
            method: .post,
            headers: [
                "Content-Type": "application/json",
                "Authorization": "Bearer \(session.accessToken)"
            ],
            body: payload
        )
        do {
            let response: LinkToken = try await client.functions
                .invoke("create-link-token", options: options)
            AppDiagnostics.event("plaid", "create_link_token", status: "success")
            return response
        } catch let FunctionsError.httpError(code, data) {
            AppDiagnostics.failure("plaid", "create_link_token", error: NSError(domain: "PlaidHTTP", code: code))
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let errorMsg = json["error"] as? String {
                throw NSError(domain: "PlaidService", code: code, userInfo: [NSLocalizedDescriptionKey: errorMsg])
            }
            throw FunctionsError.httpError(code: code, data: data)
        } catch {
            AppDiagnostics.failure("plaid", "create_link_token", error: error)
            throw error
        }
    }
    
    func exchangePublicToken(
        publicToken: String,
        institutionName: String,
        institutionId: String,
        companyId: UUID
    ) async throws -> ExchangeResponse {
        struct Request: Encodable {
            let public_token: String
            let institution_name: String
            let institution_id: String
            let company_id: UUID
        }
        
        let payload = try JSONEncoder().encode(Request(
            public_token: publicToken,
            institution_name: institutionName,
            institution_id: institutionId,
            company_id: companyId
        ))
        let session = try await client.auth.session
        let options = FunctionInvokeOptions(
            method: .post,
            headers: [
                "Content-Type": "application/json",
                "Authorization": "Bearer \(session.accessToken)"
            ],
            body: payload
        )
        do {
            let response: ExchangeResponse = try await client.functions
                .invoke("exchange-public-token", options: options)
            AppDiagnostics.event("plaid", "exchange_public_token", status: "success")
            return response
        } catch let FunctionsError.httpError(code, data) {
            AppDiagnostics.failure("plaid", "exchange_public_token", error: NSError(domain: "PlaidHTTP", code: code))
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let errorMsg = json["error"] as? String {
                throw NSError(domain: "PlaidService", code: code, userInfo: [NSLocalizedDescriptionKey: errorMsg])
            }
            throw FunctionsError.httpError(code: code, data: data)
        } catch {
            AppDiagnostics.failure("plaid", "exchange_public_token", error: error)
            throw error
        }
    }
    
    func linkInstitution(itemID: String, institutionID: UUID) async throws {
        struct LinkRequest: Encodable {
            let item_id: String
            let institution_id: String
        }
        let request = LinkRequest(item_id: itemID, institution_id: institutionID.uuidString)
        let options = FunctionInvokeOptions(body: try JSONEncoder().encode(request))
        try await client.functions.invoke("link-plaid-institution", options: options)
    }

    /// Retrieves Plaid's available transactions, cached balances, and debt details.
    /// Does not request a forced bank refresh. Keep the existing backend contract
    /// so older installed versions receive the same lower-cost behavior.
    func syncLatestAvailableData(institutionId: UUID? = nil) async throws {
        let session = try await client.auth.session
        var bodyData = Data()
        if let instId = institutionId {
            struct SyncReq: Encodable { let institution_id: UUID }
            bodyData = try JSONEncoder().encode(SyncReq(institution_id: instId))
        }
        
        let options = FunctionInvokeOptions(
            method: .post,
            headers: [
                "Content-Type": "application/json",
                "Authorization": "Bearer \(session.accessToken)"
            ],
            body: bodyData
        )
        
        struct SyncResponse: Decodable {
            let success: Bool
            let synced: Int
            let failed: Int?
            let items: [SyncItem]?
        }

        struct SyncItem: Decodable {
            let institution_name: String?
            let success: Bool
            let error: String?
        }
        
        do {
            let response: SyncResponse = try await client.functions.invoke("plaid-nightly-sync", options: options)
            if response.synced == 0 {
                if let failure = response.items?.first(where: { !$0.success }),
                   let message = failure.error {
                    throw NSError(
                        domain: "PlaidService",
                        code: 502,
                        userInfo: [NSLocalizedDescriptionKey: message]
                    )
                }
                throw NSError(domain: "PlaidService", code: 404, userInfo: [NSLocalizedDescriptionKey: "No active Plaid connection found for this bank. Plaid sync is only available for officially linked accounts."])
            }
            if let failed = response.failed, failed > 0 {
                let bank = response.items?.first(where: { !$0.success })?.institution_name ?? "A linked bank"
                throw NSError(
                    domain: "PlaidService",
                    code: 207,
                    userInfo: [NSLocalizedDescriptionKey: "\(bank) could not refresh all transactions. Other connected banks were updated."]
                )
            }
            AppDiagnostics.event("plaid", "sync_transactions", status: "success")
        } catch let FunctionsError.httpError(code, data) {
            AppDiagnostics.failure("plaid", "sync_transactions", error: NSError(domain: "PlaidHTTP", code: code))
            if let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let errorMsg = json["error"] as? String {
                throw NSError(domain: "PlaidService", code: code, userInfo: [NSLocalizedDescriptionKey: errorMsg])
            }
            throw FunctionsError.httpError(code: code, data: data)
        } catch {
            AppDiagnostics.failure("plaid", "sync_transactions", error: error)
            throw error
        }
    }
    
    struct ExchangeResponse: Decodable {
        let success: Bool
        let item_id: String
        let accounts: [PlaidAccount]
    }
    
    struct PlaidAccount: Decodable {
        let account_id: String
        let name: String
        let official_name: String?
        let type: String
        let subtype: String?
        let mask: String?
        let balances: PlaidBalances
        let account_number: String?
        let routing_number: String?
        let wire_routing_number: String?
        let is_tokenized_account_number: Bool?
        let apy: Double?
        let ownership_type: String?
        let verification_status: String?
        let persistent_account_id: String?
        let liability_details: PlaidLiabilityDetails?
    }
    
    struct PlaidLiabilityDetails: Decodable {
        // Credit Card
        let aprs: [PlaidAPR]?
        // Shared
        let next_payment_due_date: String?
        let minimum_payment_amount: Double?
        let is_overdue: Bool?
        let last_statement_balance: Double?
        
        // Mortgage
        let next_monthly_payment: Double?
        let interest_rate: PlaidInterestRate?
        let loan_term: String?
        let maturity_date: String?
        let origination_date: String?
        let origination_principal_amount: Double?
        
        // Student
        let interest_rate_percentage: Double?
        let expected_payoff_date: String?
        let loan_name: String?
        let account_number: String?
        
        var effectiveAPR: Double? {
            if let purchaseAPR = aprs?.first(where: { $0.apr_type == "purchase_apr" }) {
                return purchaseAPR.apr_percentage
            }
            if let first = aprs?.first { return first.apr_percentage }
            if let interestRate = interest_rate { return interestRate.percentage }
            if let studentRate = interest_rate_percentage { return studentRate }
            return nil
        }
        
        var effectiveMinimumPayment: Double? {
            return minimum_payment_amount ?? next_monthly_payment
        }
    }
    
    struct PlaidAPR: Decodable {
        let apr_percentage: Double
        let apr_type: String?
    }
    
    struct PlaidInterestRate: Decodable {
        let percentage: Double
    }
    
    struct PlaidBalances: Decodable {
        let current: Double?
        let available: Double?
        let limit: Double?
        let iso_currency_code: String?
        let unofficial_currency_code: String?
    }
}

extension PlaidService {
    struct InvestmentPage: Decodable {
        enum Status: String, Decodable {
            case ready, pending, consent, optIn, reconnect, disconnected, unsupported, unavailable
        }
        struct Holding: Decodable, Identifiable {
            let id: String
            let ticker, name, currency, asOf: String?
            let value, quantity, price, costBasis: Double?
        }
        struct Trade: Decodable, Identifiable {
            let id, date, type: String
            let subtype, ticker, name, description, currency, cancels: String?
            let quantity, price, fees, amount: Double?

            // Plaid signs debits positive, including purchases. Fees are already
            // reported separately and must not be added to the total again.
            var cashChange: Double? { amount.map { -$0 } }
            var action: String {
                if type == "cancel" { return "Cancellation" }
                return (subtype ?? type).replacingOccurrences(of: "_", with: " ").capitalized
            }
        }

        let status: Status
        let holdingsStatus, activityStatus: Status?
        let holdings: [Holding]?
        var transactions: [Trade]?
        var nextOffset: Int?
        let through: String?

        mutating func append(_ page: Self) throws {
            guard status == .ready, page.status == .ready, page.activityStatus == .ready,
                  let offset = nextOffset, through == page.through, let rows = page.transactions,
                  page.nextOffset.map({ $0 > offset }) ?? true else { throw URLError(.badServerResponse) }
            var ids = Set((transactions ?? []).map(\.id))
            transactions?.append(contentsOf: rows.filter { ids.insert($0.id).inserted })
            nextOffset = page.nextOffset
        }
    }

    private struct InvestmentRequest: Encodable {
        let action: String
        let company_id: UUID
        let institution_id: UUID?
        let account_id: String?
        var offset: Int?
        var through: String?
    }

    private func investmentRequest<T: Decodable>(_ body: InvestmentRequest) async throws -> T {
        let session = try await client.auth.session
        return try await client.functions.invoke("plaid-investments", options: FunctionInvokeOptions(
            method: .post, headers: ["Authorization": "Bearer \(session.accessToken)"],
            body: try JSONEncoder().encode(body)
        ))
    }

    func investmentLink(company: UUID, institution: UUID?, account: String?) async throws -> LinkToken {
        try await investmentRequest(InvestmentRequest(action: "link", company_id: company,
                                                       institution_id: institution, account_id: account))
    }

    func investments(institution: Institution, account: String, activate: Bool = false,
                     after page: InvestmentPage? = nil) async throws -> InvestmentPage {
        try await investmentRequest(InvestmentRequest(action: activate ? "activate" : "read",
            company_id: institution.companyId, institution_id: institution.id, account_id: account,
            offset: page?.nextOffset, through: page?.through))
    }
}
