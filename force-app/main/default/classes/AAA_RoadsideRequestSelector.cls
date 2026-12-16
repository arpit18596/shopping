/**
 * SOQL for the member roadside request tracker (HFS1-223 AC16-AC18, AC20).
 * Always filtered by the server-derived member Account, in user mode.
 */
public inherited sharing class AAA_RoadsideRequestSelector {

    /** The member's own roadside Case, or null when it is not theirs or not visible. */
    public static Case getForMember(Id caseId, Id accountId) {
        Id recordTypeId = AAA_MemberRequestSelector.roadsideRecordTypeId();
        if (caseId == null || accountId == null || recordTypeId == null) {
            return null;
        }
        List<Case> rows = [
            SELECT Id, CaseNumber, AAA_Request_Number__c, AAA_Service_Type__c, Status, CreatedDate,
                AAA_Technician_Name__c, AAA_ETA_Minutes__c, AAA_Vehicle_Description__c,
                AAA_Location_Address__c, AAA_Contact_Phone__c, AAA_Charges_Apply__c, AAA_Submitted_Via__c
            FROM Case
            WHERE Id = :caseId AND AccountId = :accountId AND RecordTypeId = :recordTypeId
            WITH USER_MODE
            LIMIT 1
        ];
        return rows.isEmpty() ? null : rows[0];
    }

    /**
     * Re-reads Cases just created for the member (request number formula, current status).
     * User mode: the member keeps Read access through the sharing set after the assignment rule
     * moves ownership to the roadside queue.
     */
    public static List<Case> getCreated(Set<Id> caseIds, Id accountId) {
        if (caseIds == null || caseIds.isEmpty() || accountId == null) {
            return new List<Case>();
        }
        return [
            SELECT Id, CaseNumber, AAA_Request_Number__c, AAA_Service_Type__c, Status, CreatedDate,
                AAA_Technician_Name__c, AAA_ETA_Minutes__c, AAA_Vehicle_Description__c,
                AAA_Location_Address__c, AAA_Contact_Phone__c, AAA_Charges_Apply__c, AAA_Submitted_Via__c
            FROM Case
            WHERE Id IN :caseIds AND AccountId = :accountId
            WITH USER_MODE
        ];
    }
}
