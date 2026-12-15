@isTest
private class AAA_VehicleSelectorTest {

    @testSetup
    static void setup() {
        User owner = AAA_TestDataFactory.createRoleOwner();
        Account member = AAA_TestDataFactory.createPersonAccount('Jordan', 'Miller', '94105', owner.Id);
        Account other = AAA_TestDataFactory.createPersonAccount('Other', 'Person', '94105', owner.Id);
        insert new List<AAA_Vehicle__c>{
            new AAA_Vehicle__c(Name = '2021 Toyota RAV4', AAA_Member__c = member.Id, AAA_Year__c = '2021',
                AAA_Make__c = 'Toyota', AAA_Model__c = 'RAV4', AAA_Colour__c = 'Blue', AAA_Licence_Plate__c = '7KDL294'),
            new AAA_Vehicle__c(Name = '2009 Retired Car', AAA_Member__c = member.Id, AAA_Year__c = '2009',
                AAA_Make__c = 'Saab', AAA_Model__c = '9-3', AAA_Colour__c = 'Black', AAA_Licence_Plate__c = 'OLD1',
                AAA_Active__c = false),
            new AAA_Vehicle__c(Name = '2018 Honda Civic', AAA_Member__c = other.Id, AAA_Year__c = '2018',
                AAA_Make__c = 'Honda', AAA_Model__c = 'Civic', AAA_Colour__c = 'Red', AAA_Licence_Plate__c = 'OTHER1')
        };
    }

    private static User adminUser() {
        User u = new User(
            Alias = 'aaavsl', Email = 'aaa.vehicles@example.com', EmailEncodingKey = 'UTF-8',
            LastName = 'Vehicles', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
            ProfileId = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1].Id,
            TimeZoneSidKey = 'America/Los_Angeles',
            Username = 'aaa.vehicles.' + DateTime.now().getTime() + '@example.com.test'
        );
        insert u;
        insert new PermissionSetAssignment(
            AssigneeId = u.Id,
            PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'AAA_Membership_Admin' LIMIT 1].Id
        );
        return u;
    }

    @isTest
    static void returnsOnlyActiveVehiclesOfTheMember() {
        Id memberId = [SELECT Id FROM Account WHERE LastName = 'Miller' LIMIT 1].Id;
        Id otherVehicle = [SELECT Id FROM AAA_Vehicle__c WHERE AAA_Licence_Plate__c = 'OTHER1' LIMIT 1].Id;
        Id ownVehicle = [SELECT Id FROM AAA_Vehicle__c WHERE AAA_Licence_Plate__c = '7KDL294' LIMIT 1].Id;
        System.runAs(adminUser()) {
            Test.startTest();
            List<AAA_Vehicle__c> rows = AAA_VehicleSelector.getActiveForAccount(memberId);
            Assert.areEqual(1, rows.size(), 'Retired and other members vehicles are hidden');
            Assert.areEqual('7KDL294', rows[0].AAA_Licence_Plate__c);
            Assert.isNotNull(AAA_VehicleSelector.getByIdForAccount(ownVehicle, memberId));
            Assert.isNull(AAA_VehicleSelector.getByIdForAccount(otherVehicle, memberId), 'Ownership enforced');
            Test.stopTest();
        }
        Assert.areEqual(0, AAA_VehicleSelector.getActiveForAccount(null).size());
        Assert.isNull(AAA_VehicleSelector.getByIdForAccount(null, memberId));
    }

    @isTest
    static void vehicleYearMustBeFourDigits() {
        Id memberId = [SELECT Id FROM Account WHERE LastName = 'Miller' LIMIT 1].Id;
        try {
            insert new AAA_Vehicle__c(Name = 'Bad', AAA_Member__c = memberId, AAA_Year__c = '21',
                AAA_Make__c = 'Kia', AAA_Model__c = 'Rio', AAA_Colour__c = 'White', AAA_Licence_Plate__c = 'BAD1');
            Assert.fail('Validation rule should reject a 2-digit year');
        } catch (DmlException e) {
            Assert.isTrue(e.getMessage().contains('4-digit'));
        }
    }
}
