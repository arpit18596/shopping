/**
 * All SOQL for AAA_Vehicle__c read by signed-in members (HFS1-223).
 * Runs in user mode so the member sharing set and profile FLS decide visibility.
 */
public inherited sharing class AAA_VehicleSelector {
    public static final Integer PICKER_LIMIT = 20;

    /** Member's active saved vehicles, newest first. */
    public static List<AAA_Vehicle__c> getActiveForAccount(Id accountId) {
        if (accountId == null) {
            return new List<AAA_Vehicle__c>();
        }
        return [
            SELECT Id, Name, AAA_Year__c, AAA_Make__c, AAA_Model__c, AAA_Colour__c,
                AAA_Licence_Plate__c, AAA_Member__c, AAA_Active__c
            FROM AAA_Vehicle__c
            WHERE AAA_Member__c = :accountId AND AAA_Active__c = true
            WITH USER_MODE
            ORDER BY CreatedDate DESC
            LIMIT :PICKER_LIMIT
        ];
    }

    /** One vehicle, only when it belongs to the given member Account; null otherwise. */
    public static AAA_Vehicle__c getByIdForAccount(Id vehicleId, Id accountId) {
        if (vehicleId == null || accountId == null) {
            return null;
        }
        List<AAA_Vehicle__c> rows = [
            SELECT Id, Name, AAA_Year__c, AAA_Make__c, AAA_Model__c, AAA_Colour__c,
                AAA_Licence_Plate__c, AAA_Member__c, AAA_Active__c
            FROM AAA_Vehicle__c
            WHERE Id = :vehicleId AND AAA_Member__c = :accountId
            WITH USER_MODE
            LIMIT 1
        ];
        return rows.isEmpty() ? null : rows[0];
    }
}
