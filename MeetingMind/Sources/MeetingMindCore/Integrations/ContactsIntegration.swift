import Foundation
import Contacts

// MARK: - ContactsIntegration
// Optional integration for matching action item owners to real contacts.
// Entirely optional — app works perfectly without this.

actor ContactsIntegration {
    
    private let store = CNContactStore()
    private(set) var hasAccess = false
    
    // MARK: - Permission
    
    func requestAccess() async throws -> Bool {
        let granted = try await store.requestAccess(for: .contacts)
        hasAccess = granted
        return granted
    }
    
    func checkAccess() -> Bool {
        let status = CNContactStore.authorizationStatus(for: .contacts)
        hasAccess = (status == .authorized)
        return hasAccess
    }
    
    // MARK: - Name Matching
    
    /// Check if a name matches a known contact
    func matchContact(name: String) async -> ContactMatch? {
        guard hasAccess || checkAccess() else { return nil }
        
        let keysToFetch: [CNKeyDescriptor] = [
            CNContactGivenNameKey as CNKeyDescriptor,
            CNContactFamilyNameKey as CNKeyDescriptor,
            CNContactEmailAddressesKey as CNKeyDescriptor,
            CNContactIdentifierKey as CNKeyDescriptor,
        ]
        
        let predicate = CNContact.predicateForContacts(matchingName: name)
        
        do {
            let contacts = try store.unifiedContacts(matching: predicate, keysToFetch: keysToFetch)
            
            guard let contact = contacts.first else { return nil }
            
            return ContactMatch(
                identifier: contact.identifier,
                fullName: "\(contact.givenName) \(contact.familyName)".trimmingCharacters(in: .whitespace),
                email: contact.emailAddresses.first?.value as String?
            )
        } catch {
            Log.database.warning("Contact lookup failed: \(error.localizedDescription)")
            return nil
        }
    }
    
    /// Check if a name likely refers to the user themselves
    func isCurrentUser(name: String) -> Bool {
        let selfIndicators = ["me", "i", "myself", "i'll", "i will", "mine"]
        return selfIndicators.contains(name.lowercased().trimmingCharacters(in: .whitespace))
    }
}

/// A matched contact
struct ContactMatch: Sendable {
    let identifier: String
    let fullName: String
    let email: String?
}
