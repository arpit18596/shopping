/**
 * Shared test data for the AAA member portal tests.
 */
@isTest
public class AAA_TestDataFactory {

    /** Marks test accounts so the org's demo Case automation skips them. */
    public static final String DEMO_BATCH_ID = 'AAA_TEST';

    /**
     * Internal user with a role, used as the Person Account owner (portal accounts need a role-bearing owner).
     * Reuses an existing internal role; inserting a role per test class locks the role hierarchy in parallel runs.
     */
    public static User createRoleOwner() {
        User owner;
        System.runAs(new User(Id = UserInfo.getUserId())) {
            List<UserRole> roles = [SELECT Id FROM UserRole WHERE PortalType = 'None' ORDER BY DeveloperName LIMIT 1];
            UserRole role;
            if (roles.isEmpty()) {
                role = new UserRole(Name = 'AAA Test Owner Role', DeveloperName = 'AAA_Test_Owner_Role_' + Crypto.getRandomInteger().format().replaceAll('[^0-9]', ''));
                insert role;
            } else {
                role = roles[0];
            }
            owner = new User(
                Alias = 'aaaown', Email = 'aaa.owner@example.com', EmailEncodingKey = 'UTF-8',
                LastName = 'Owner', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
                ProfileId = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1].Id,
                TimeZoneSidKey = 'America/Los_Angeles', UserRoleId = role.Id,
                Username = 'aaa.owner.' + DateTime.now().getTime() + '@example.com.test'
            );
            insert owner;
        }
        return owner;
    }

    /** Turns off the org's demo Case automation (hierarchy switch) for the test context. */
    public static void disableDemoCaseAutomation() {
        insert new xDO_Tool_ProcessAutomationSwitch__c(
            SetupOwnerId = UserInfo.getOrganizationId(), xDO_Tool_ProcessAutomation__c = false
        );
    }

    public static AAA_Regional_Club__c createClub(String name, String code) {
        AAA_Regional_Club__c club = new AAA_Regional_Club__c(Name = name, AAA_Club_Code__c = code, AAA_Active__c = true);
        insert club;
        return club;
    }

    public static AAA_Club_ZIP__c createZip(Id clubId, String zip) {
        AAA_Club_ZIP__c row = new AAA_Club_ZIP__c(Name = zip, AAA_ZIP_Code__c = zip, AAA_Regional_Club__c = clubId);
        insert row;
        return row;
    }

    public static Account createPersonAccount(String firstName, String lastName, String zip, Id ownerId) {
        Id rtId = Schema.SObjectType.Account.getRecordTypeInfosByDeveloperName().get('PersonAccount').getRecordTypeId();
        Account a = new Account(
            RecordTypeId = rtId, FirstName = firstName, LastName = lastName,
            PersonMailingPostalCode = zip, PersonEmail = firstName.toLowerCase() + '@example.com',
            analyticsdemo_batch_id__c = DEMO_BATCH_ID
        );
        if (ownerId != null) {
            a.OwnerId = ownerId;
        }
        insert a;
        return a;
    }

    public static AAA_Membership__c createMembership(Id accountId, String num, String status, Id clubId) {
        AAA_Membership__c m = new AAA_Membership__c(
            Name = 'Test Membership ' + num, AAA_Membership_Number__c = num,
            AAA_Primary_Member__c = accountId, AAA_Tier__c = 'Premier', AAA_Status__c = status,
            AAA_Member_Since__c = Date.newInstance(2014, 1, 1), AAA_Expiry_Date__c = Date.newInstance(2027, 9, 30),
            AAA_Free_Calls_Allowed__c = 4, AAA_Free_Calls_Used__c = 1, AAA_Regional_Club__c = clubId
        );
        insert m;
        return m;
    }
}
