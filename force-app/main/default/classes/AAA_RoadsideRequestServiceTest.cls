@isTest
private class AAA_RoadsideRequestServiceTest {

    private static final String AGENT_USERNAME_PREFIX = 'aaa.roadside.agent';

    @testSetup
    static void setup() {
        // Setup-object DML (User, PermissionSetAssignment) runs in its own context to avoid MIXED_DML_OPERATION.
        System.runAs(new User(Id = UserInfo.getUserId())) {
            User u = new User(
                Alias = 'aaarsa', Email = 'aaa.roadside@example.com', EmailEncodingKey = 'UTF-8',
                LastName = 'Roadside', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
                ProfileId = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1].Id,
                TimeZoneSidKey = 'America/Los_Angeles',
                Username = AGENT_USERNAME_PREFIX + '.' + DateTime.now().getTime() + '@example.com.test'
            );
            insert u;
            insert new PermissionSetAssignment(
                AssigneeId = u.Id,
                PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'AAA_Membership_Admin' LIMIT 1].Id
            );
        }
        User owner = AAA_TestDataFactory.createRoleOwner();
        AAA_TestDataFactory.disableDemoCaseAutomation();
        AAA_Regional_Club__c club = AAA_TestDataFactory.createClub('AAA Northern California', 'NCA');
        Account member = AAA_TestDataFactory.createPersonAccount('Jordan', 'Miller', '94105', owner.Id);
        AAA_TestDataFactory.createMembership(member.Id, '4382120045778', 'Active', club.Id);
        Account lapsed = AAA_TestDataFactory.createPersonAccount('Lapsed', 'Member', '94105', owner.Id);
        AAA_TestDataFactory.createMembership(lapsed.Id, '4382120045790', 'Expired', club.Id);
        Account other = AAA_TestDataFactory.createPersonAccount('Other', 'Person', '94105', owner.Id);
        AAA_TestDataFactory.createMembership(other.Id, '4382120045799', 'Active', club.Id);
        insert new List<AAA_Vehicle__c>{
            new AAA_Vehicle__c(Name = '2021 Toyota RAV4', AAA_Member__c = member.Id, AAA_Year__c = '2021',
                AAA_Make__c = 'Toyota', AAA_Model__c = 'RAV4', AAA_Colour__c = 'Blue', AAA_Licence_Plate__c = '7KDL294'),
            new AAA_Vehicle__c(Name = '2018 Honda Civic', AAA_Member__c = other.Id, AAA_Year__c = '2018',
                AAA_Make__c = 'Honda', AAA_Model__c = 'Civic', AAA_Colour__c = 'Red', AAA_Licence_Plate__c = 'OTHER1')
        };
    }

    /** Internal user with the feature's field grants (created in @testSetup), so user-mode SOQL/DML are exercised. */
    private static User agentUser() {
        return [SELECT Id FROM User WHERE Username LIKE 'aaa.roadside.agent%' LIMIT 1];
    }

    private static Id useMember(String lastName) {
        Account a = [SELECT Id FROM Account WHERE LastName = :lastName LIMIT 1];
        AAA_RoadsideRequestService.MemberContext ctx = new AAA_RoadsideRequestService.MemberContext();
        ctx.accountId = a.Id;
        ctx.phone = '(555) 014-2290';
        AAA_RoadsideRequestService.contextOverride = ctx;
        return a.Id;
    }

    private static AAA_RoadsideRequestService.SubmitRequestDTO savedVehicleRequest(String serviceType) {
        AAA_RoadsideRequestService.SubmitRequestDTO req = new AAA_RoadsideRequestService.SubmitRequestDTO();
        req.serviceType = serviceType;
        req.vehicleId = [SELECT Id FROM AAA_Vehicle__c WHERE AAA_Licence_Plate__c = '7KDL294' LIMIT 1].Id;
        req.locationText = 'Walmart parking lot, Main St';
        req.contactPhone = '(555) 014-2290';
        return req;
    }

    private static Decimal callsUsed(Id accountId) {
        return [SELECT AAA_Free_Calls_Used__c FROM AAA_Membership__c WHERE AAA_Primary_Member__c = :accountId WITH SYSTEM_MODE LIMIT 1]
            .AAA_Free_Calls_Used__c;
    }

    @isTest
    static void formContextShowsEntitlementsAndVehicles() {
        useMember('Miller');
        System.runAs(agentUser()) {
            Test.startTest();
            AAA_RoadsideRequestService.FormContextDTO ctx = AAA_RoadsideRequestController.getFormContext();
            Test.stopTest();
            Assert.isTrue(ctx.isActive, 'AC2 active member');
            Assert.areEqual('Premier', ctx.tier);
            Assert.areEqual('3 of 4 left', ctx.callsLabel, 'AC7');
            Assert.isFalse(ctx.noCallsLeft);
            Assert.areEqual(200, ctx.towMiles, 'AC9 Premier tow miles');
            Assert.isTrue(ctx.freeFuel, 'AC10 Premier free fuel');
            Assert.areEqual('(555) 014-2290', ctx.phone, 'AC6 phone pre-filled');
            Assert.areEqual(1, ctx.vehicles.size(), 'Only own vehicles (AC20)');
            Assert.areEqual('2021 Toyota RAV4 \u00B7 Blue \u00B7 7KDL294', ctx.vehicles[0].label);
            Assert.areEqual(AAA_RoadsideRequestService.RENEW_URL, ctx.renewUrl);
        }
    }

    @isTest
    static void activeMemberSubmitCreatesSubmittedCaseAndUsesACall() {
        Id accountId = useMember('Miller');
        AAA_RoadsideRequestService.SubmitRequestDTO req = savedVehicleRequest('Battery');
        req.latitude = 37.7749;
        req.longitude = -122.4194;
        AAA_PortalResponse res;
        System.runAs(agentUser()) {
            Test.startTest();
            res = AAA_RoadsideRequestController.submitRequest(JSON.serialize(req));
            Test.stopTest();
        }
        Assert.isTrue(res.success, 'AC11 ' + res.message);
        Assert.areEqual(AAA_PortalResponse.CODE_SUCCESS, res.code);
        Map<String, Object> payload = (Map<String, Object>) JSON.deserializeUntyped(res.payload);
        Case c = [
            SELECT Status, AccountId, AAA_Membership__c, AAA_Service_Type__c, AAA_Vehicle__c, AAA_Vehicle_Description__c,
                AAA_Location_Address__c, AAA_Contact_Phone__c, AAA_Submitted_Via__c, Origin, AAA_Charges_Apply__c,
                AAA_Request_Number__c, RecordType.DeveloperName, AAA_Breakdown_Location__Latitude__s, Owner.Name
            FROM Case WHERE Id = :(String) payload.get('caseId') WITH SYSTEM_MODE
        ];
        Assert.areEqual('Submitted', c.Status, 'AC11');
        Assert.areEqual('Submitted', (String) payload.get('status'), 'AC12');
        Assert.areEqual(c.AAA_Request_Number__c, (String) payload.get('requestNumber'), 'AC12');
        Assert.isTrue(c.AAA_Request_Number__c.startsWith('RSA-'));
        Assert.areEqual(accountId, c.AccountId, 'AC15 visible in My requests');
        Assert.areEqual('Roadside_Assistance', c.RecordType.DeveloperName);
        Assert.areEqual('Battery', c.AAA_Service_Type__c);
        Assert.isNotNull(c.AAA_Vehicle__c);
        Assert.areEqual('2021 Toyota RAV4 \u00B7 Blue \u00B7 7KDL294', c.AAA_Vehicle_Description__c);
        Assert.areEqual('Portal', c.AAA_Submitted_Via__c);
        Assert.areEqual('Community', c.Origin);
        Assert.isFalse(c.AAA_Charges_Apply__c);
        Assert.areEqual(37.7749, c.AAA_Breakdown_Location__Latitude__s);
        Assert.areEqual(2, callsUsed(accountId), 'AC13 one call used');
        Assert.areEqual(1, AAA_MemberRequestSelector.getRoadsideCases(accountId).size(), 'AC15');
    }

    @isTest
    static void zeroCallsLeftFlagsChargesButStillSubmits() {
        Id accountId = useMember('Miller');
        User agent = agentUser();
        AAA_Membership__c m = [SELECT Id FROM AAA_Membership__c WHERE AAA_Primary_Member__c = :accountId LIMIT 1];
        m.AAA_Free_Calls_Used__c = 4;
        update m;
        AAA_PortalResponse res;
        AAA_RoadsideRequestService.FormContextDTO ctx;
        System.runAs(agent) {
            Test.startTest();
            ctx = AAA_RoadsideRequestService.getFormContext();
            res = AAA_RoadsideRequestService.submitRequest(savedVehicleRequest('Tow'), null);
            Test.stopTest();
        }
        Assert.isTrue(ctx.noCallsLeft, 'AC8');
        Assert.areEqual('0 of 4 left', ctx.callsLabel, 'AC7');
        Assert.isTrue(res.success, 'AC8 can still submit: ' + res.message);
        Case c = [SELECT AAA_Charges_Apply__c FROM Case WHERE AccountId = :accountId WITH SYSTEM_MODE LIMIT 1];
        Assert.isTrue(c.AAA_Charges_Apply__c, 'AC8 charges apply');
        Assert.areEqual(5, callsUsed(accountId));
    }

    @isTest
    static void inactiveMembershipIsBlockedWithNoRecords() {
        Id accountId = useMember('Member');
        AAA_RoadsideRequestService.SubmitRequestDTO req = savedVehicleRequest('Lockout');
        req.vehicleId = null;
        req.newVehicle = newVehicle('2020');
        AAA_PortalResponse res;
        AAA_RoadsideRequestService.FormContextDTO ctx;
        System.runAs(agentUser()) {
            Test.startTest();
            ctx = AAA_RoadsideRequestService.getFormContext();
            res = AAA_RoadsideRequestService.submitRequest(req, 'Portal');
            Test.stopTest();
        }
        Assert.isFalse(ctx.isActive, 'AC2');
        Assert.areEqual('Expired', ctx.membershipStatus);
        Assert.isFalse(res.success);
        Assert.areEqual(AAA_PortalResponse.CODE_NOT_ACTIVE, res.code, 'AC2');
        Assert.isTrue(res.payload.contains('renewUrl'));
        Assert.areEqual(0, [SELECT COUNT() FROM Case WHERE AccountId = :accountId WITH SYSTEM_MODE], 'No request created');
        Assert.areEqual(0, [SELECT COUNT() FROM AAA_Vehicle__c WHERE AAA_Member__c = :accountId WITH SYSTEM_MODE]);
        Assert.areEqual(1, callsUsed(accountId), 'No call used');
    }

    @isTest
    static void missingDetailsReturnValidationFieldMap() {
        Id accountId = useMember('Miller');
        AAA_RoadsideRequestService.SubmitRequestDTO req = new AAA_RoadsideRequestService.SubmitRequestDTO();
        req.serviceType = 'Helicopter';
        req.latitude = 120;
        req.contactPhone = 'abc';
        AAA_PortalResponse res;
        System.runAs(agentUser()) {
            Test.startTest();
            res = AAA_RoadsideRequestService.submitRequest(req, 'Portal');
            Test.stopTest();
        }
        Assert.areEqual(AAA_PortalResponse.CODE_VALIDATION, res.code, 'AC14');
        Map<String, Object> errors = (Map<String, Object>) JSON.deserializeUntyped(res.payload);
        Assert.isTrue(errors.containsKey('serviceType'), 'AC3');
        Assert.isTrue(errors.containsKey('vehicle'), 'AC4');
        Assert.isTrue(errors.containsKey('location'), 'AC5');
        Assert.isTrue(errors.containsKey('contactPhone'), 'AC6');
        Assert.areEqual(0, [SELECT COUNT() FROM Case WHERE AccountId = :accountId WITH SYSTEM_MODE], 'Nothing created');
    }

    @isTest
    static void incompleteNewVehicleIsRejected() {
        AAA_RoadsideRequestService.SubmitRequestDTO req = savedVehicleRequest('Tow');
        req.vehicleId = null;
        req.newVehicle = new AAA_RoadsideRequestService.VehicleDTO();
        req.newVehicle.year = '21';
        req.newVehicle.make = 'A very long make name that is far longer than forty characters';
        Map<String, String> errors = AAA_RoadsideRequestService.validate(req);
        Assert.isTrue(errors.containsKey('year'));
        Assert.isTrue(errors.containsKey('make'));
        Assert.isTrue(errors.containsKey('model'));
        Assert.isTrue(errors.containsKey('colour'));
        Assert.isTrue(errors.containsKey('plate'));
        Assert.isTrue(AAA_RoadsideRequestService.validate(null).containsKey('form'));
        req.newVehicle = null;
        req.vehicleId = 'not-an-id';
        Assert.isTrue(AAA_RoadsideRequestService.validate(req).containsKey('vehicle'));
    }

    @isTest
    static void newVehicleIsSavedToProfile() {
        Id accountId = useMember('Miller');
        AAA_RoadsideRequestService.SubmitRequestDTO req = savedVehicleRequest('Flat Tyre');
        req.vehicleId = null;
        req.newVehicle = newVehicle('2019');
        AAA_PortalResponse res;
        System.runAs(agentUser()) {
            Test.startTest();
            res = AAA_RoadsideRequestService.submitRequest(req, 'Portal');
            Test.stopTest();
        }
        Assert.isTrue(res.success, res.message);
        AAA_Vehicle__c v = [
            SELECT Name, AAA_Licence_Plate__c, AAA_Active__c FROM AAA_Vehicle__c
            WHERE AAA_Member__c = :accountId AND AAA_Year__c = '2019' WITH SYSTEM_MODE
        ];
        Assert.areEqual('2019 Ford Focus', v.Name, 'AC4');
        Assert.areEqual('8ABC123', v.AAA_Licence_Plate__c, 'Plate upper-cased, spaces trimmed');
        Assert.isTrue(v.AAA_Active__c);
    }

    @isTest
    static void anotherMembersVehicleIsDenied() {
        Id accountId = useMember('Miller');
        AAA_RoadsideRequestService.SubmitRequestDTO req = savedVehicleRequest('Tow');
        req.vehicleId = [SELECT Id FROM AAA_Vehicle__c WHERE AAA_Licence_Plate__c = 'OTHER1' LIMIT 1].Id;
        AAA_PortalResponse res;
        System.runAs(agentUser()) {
            res = AAA_RoadsideRequestService.submitRequest(req, 'Portal');
        }
        Assert.areEqual(AAA_PortalResponse.CODE_ACCESS_DENIED, res.code);
        Assert.areEqual(0, [SELECT COUNT() FROM Case WHERE AccountId = :accountId WITH SYSTEM_MODE]);
    }

    @isTest
    static void trackerReturnsOwnRequestOnlyWithLatestValues() {
        useMember('Miller');
        User u = agentUser();
        AAA_PortalResponse res;
        System.runAs(u) {
            res = AAA_RoadsideRequestService.submitRequest(savedVehicleRequest('Battery'), 'Portal');
        }
        Assert.isTrue(res.success, 'Submit must succeed before tracking: ' + res.message);
        Assert.isNotNull(res.payload, 'Submit payload missing: ' + res.message);
        Id caseId = (Id) ((Map<String, Object>) JSON.deserializeUntyped(res.payload)).get('caseId');
        update new Case(Id = caseId, Status = 'En Route', AAA_Technician_Name__c = 'Sam', AAA_ETA_Minutes__c = 18);
        System.runAs(u) {
            Test.startTest();
            AAA_RoadsideRequestService.RequestDTO dto = AAA_RoadsideRequestController.getRequest(caseId);
            Assert.areEqual('En Route', dto.status, 'AC18');
            Assert.areEqual(3, dto.statusStep, 'AC16');
            Assert.areEqual('Sam', dto.technician, 'AC17');
            Assert.areEqual(18, dto.etaMinutes, 'AC17');
            Assert.areEqual('Battery', dto.serviceType);

            useMember('Person');
            try {
                AAA_RoadsideRequestController.getRequest(caseId);
                Assert.fail('Another member must not see this request (AC20)');
            } catch (AuraHandledException e) {
                Assert.isNotNull(e.getMessage());
            }
            Test.stopTest();
        }
    }

    @isTest
    static void bulkSubmitUsesOneCallPerRequest() {
        Id accountId = useMember('Miller');
        List<AAA_RoadsideRequestService.SubmitRequestDTO> reqs = new List<AAA_RoadsideRequestService.SubmitRequestDTO>();
        for (Integer i = 0; i < 4; i++) {
            reqs.add(savedVehicleRequest('Fuel Delivery'));
        }
        reqs.add(new AAA_RoadsideRequestService.SubmitRequestDTO());
        List<AAA_PortalResponse> results;
        System.runAs(agentUser()) {
            Test.startTest();
            results = AAA_RoadsideRequestService.submitRequests(reqs, 'AI Assistant');
            Test.stopTest();
        }
        Assert.areEqual(5, results.size());
        Assert.areEqual(AAA_PortalResponse.CODE_VALIDATION, results[4].code);
        Assert.areEqual(4, [SELECT COUNT() FROM Case WHERE AccountId = :accountId WITH SYSTEM_MODE]);
        Assert.areEqual(3, [SELECT COUNT() FROM Case WHERE AccountId = :accountId AND AAA_Charges_Apply__c = false WITH SYSTEM_MODE],
            'Only the 3 remaining free calls are free');
        Assert.areEqual(5, callsUsed(accountId));
        Assert.areEqual(0, AAA_RoadsideRequestService.submitRequests(null, null).size());
    }

    @isTest
    static void noMemberContextIsRefused() {
        AAA_RoadsideRequestService.contextOverride = new AAA_RoadsideRequestService.MemberContext();
        AAA_PortalResponse res = AAA_RoadsideRequestService.submitRequest(new AAA_RoadsideRequestService.SubmitRequestDTO(), null);
        Assert.areEqual(AAA_PortalResponse.CODE_ACCESS_DENIED, res.code);
        try {
            AAA_RoadsideRequestController.getFormContext();
            Assert.fail('Expected an error without a member');
        } catch (AuraHandledException e) {
            Assert.areEqual(AAA_RoadsideRequestService.CODE_NO_MEMBER, e.getMessage(),
                'A user without a member record gets the NO_MEMBER code, not the generic error');
        }
        AAA_RoadsideRequestService.contextOverride = null;
        try {
            AAA_RoadsideRequestService.getRequest(null);
            Assert.fail('Internal user has no member context');
        } catch (AAA_RoadsideRequestService.RoadsideException e) {
            Assert.isTrue(e.getMessage().contains('No member'));
            Assert.areEqual(AAA_RoadsideRequestService.CODE_NO_MEMBER, e.code);
        }
        Assert.areEqual(AAA_PortalResponse.CODE_VALIDATION, AAA_RoadsideRequestController.submitRequest('{not json').code);
    }

    @isTest
    static void helpersHandleEdgeCases() {
        Assert.areEqual(0, AAA_RoadsideRequestService.statusStep('New'));
        Assert.areEqual(1, AAA_RoadsideRequestService.statusStep('Submitted'));
        Assert.areEqual(2, AAA_RoadsideRequestService.statusStep('Assigned'));
        Assert.areEqual(4, AAA_RoadsideRequestService.statusStep('Completed'));
        Assert.areEqual('', AAA_RoadsideRequestService.describeVehicle(null));
        Assert.areEqual('Old car', AAA_RoadsideRequestService.describeVehicle(new AAA_Vehicle__c(Name = 'Old car')));
        Assert.areEqual(0, AAA_RoadsideRequestService.remainingCalls(null));
        Assert.areEqual(5, AAA_RoadsideRequestService.towMiles(new AAA_Membership__c(AAA_Tier__c = 'Classic')));
        Assert.areEqual(0, AAA_RoadsideRequestService.towMiles(new AAA_Membership__c()));
        AAA_RoadsideRequestService.FormContextDTO dto = new AAA_RoadsideRequestService.FormContextDTO();
        AAA_RoadsideRequestService.applyMembership(dto, null);
        Assert.isFalse(dto.hasMembership);
        Assert.areEqual('0 of 4 left', dto.callsLabel);
        AAA_RoadsideRequestService.RequestDTO r = AAA_RoadsideRequestService.toRequestDto(new Case(Status = 'Assigned'));
        Assert.areEqual(2, r.statusStep);
        Assert.isNull(r.etaMinutes);
    }

    private static AAA_RoadsideRequestService.VehicleDTO newVehicle(String year) {
        AAA_RoadsideRequestService.VehicleDTO v = new AAA_RoadsideRequestService.VehicleDTO();
        v.year = year;
        v.make = 'Ford';
        v.model = 'Focus';
        v.colour = 'Grey';
        v.plate = ' 8abc 123 ';
        return v;
    }
}
