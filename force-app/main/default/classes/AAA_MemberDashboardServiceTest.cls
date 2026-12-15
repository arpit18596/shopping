@isTest
private class AAA_MemberDashboardServiceTest {

    @testSetup
    static void setup() {
        System.runAs(new User(Id = UserInfo.getUserId())) {
            User u = new User(
                Alias = 'aaadsh', Email = 'aaa.dash@example.com', EmailEncodingKey = 'UTF-8',
                LastName = 'Dash', LanguageLocaleKey = 'en_US', LocaleSidKey = 'en_US',
                ProfileId = [SELECT Id FROM Profile WHERE Name = 'System Administrator' LIMIT 1].Id,
                TimeZoneSidKey = 'America/Los_Angeles',
                Username = 'aaa.dash.agent.' + DateTime.now().getTime() + '@example.com.test'
            );
            insert u;
            insert new PermissionSetAssignment(
                AssigneeId = u.Id,
                PermissionSetId = [SELECT Id FROM PermissionSet WHERE Name = 'AAA_Membership_Admin' LIMIT 1].Id
            );
        }
        User owner = AAA_TestDataFactory.createRoleOwner();
        AAA_TestDataFactory.disableDemoCaseAutomation();
        AAA_Regional_Club__c nca = AAA_TestDataFactory.createClub('AAA Northern California', 'NCA');
        Account member = AAA_TestDataFactory.createPersonAccount('Jordan', 'Miller', '94105', owner.Id);
        AAA_TestDataFactory.createMembership(member.Id, '4382120045778', 'Active', nca.Id);
        Account other = AAA_TestDataFactory.createPersonAccount('Other', 'Person', '94105', owner.Id);
        AAA_TestDataFactory.createMembership(other.Id, '4382120045799', 'Active', nca.Id);
        insert new List<Lead>{
            new Lead(LastName = 'Miller', Company = 'Jordan Miller', AAA_Member__c = member.Id),
            new Lead(LastName = 'Person', Company = 'Other Person', AAA_Member__c = other.Id)
        };
    }

    private static void useMember(String lastName, String clubName) {
        Account a = [SELECT Id, FirstName, LastName FROM Account WHERE LastName = :lastName LIMIT 1];
        AAA_MemberDashboardService.MemberContext ctx = new AAA_MemberDashboardService.MemberContext();
        ctx.accountId = a.Id;
        ctx.firstName = a.FirstName;
        ctx.lastName = a.LastName;
        ctx.clubName = clubName;
        AAA_MemberDashboardService.contextOverride = ctx;
    }

    @isTest
    static void buildsDashboardForOwnMemberOnly() {
        useMember('Miller', 'AAA Northern California');
        Test.startTest();
        AAA_MemberDashboardService.DashboardDTO dto = AAA_MemberDashboardController.getDashboard();
        Test.stopTest();
        Assert.areEqual('Jordan', dto.firstName, 'AC14');
        Assert.areEqual('JM', dto.initials);
        Assert.areEqual('AAA Northern California', dto.clubName, 'AC14');
        Assert.areEqual('4382120045778', dto.membership.membershipNumber, 'Own membership only (AC19)');
        Assert.areEqual('Premier', dto.membership.tier, 'AC15');
        Assert.areEqual(Date.newInstance(2027, 9, 30), dto.membership.expiry, 'AC15');
        Assert.isTrue(dto.membership.isActive);
        Assert.areEqual('3 of 4 left', dto.freeCalls.label, 'AC16');
        Assert.areEqual(200, dto.towMiles);
        Assert.areEqual(1, dto.quoteCount, 'Only own quotes are counted (AC19)');
        Assert.areEqual(1, dto.requests.size(), 'AC17 quote appears in My requests');
        Assert.areEqual('Insurance', dto.requests[0].type);
        Assert.isTrue(dto.requests[0].requestNumber.startsWith('INS-'));
    }

    @isTest
    static void missingClubFallsBackToAaa() {
        useMember('Person', null);
        AAA_MemberDashboardService.DashboardDTO dto = AAA_MemberDashboardService.build();
        Assert.areEqual('AAA', dto.clubName);
    }

    @isTest
    static void nonMemberUserGetsError() {
        AAA_MemberDashboardService.contextOverride = new AAA_MemberDashboardService.MemberContext();
        try {
            AAA_MemberDashboardController.getDashboard();
            Assert.fail('Expected an error for a user without a member account');
        } catch (AuraHandledException e) {
            Assert.isNotNull(e.getMessage());
        }
    }

    @isTest
    static void internalUserWithoutContactIsRefused() {
        try {
            AAA_MemberDashboardService.build();
            Assert.fail('Internal user has no member context');
        } catch (AAA_MemberDashboardService.DashboardException e) {
            Assert.isTrue(e.getMessage().contains('No member'));
        }
    }

    @isTest
    static void mapsCasesAndSortsNewestFirst() {
        Case c = new Case(Status = 'En Route', AAA_Service_Type__c = 'Battery',
            AAA_Technician_Name__c = 'Sam', AAA_ETA_Minutes__c = 18, AAA_Submitted_Via__c = 'AI Assistant');
        AAA_MemberDashboardService.RequestDTO caseDto = AAA_MemberDashboardService.fromCase(c);
        Assert.areEqual(3, caseDto.statusStep);
        Assert.areEqual('Battery', caseDto.typeLabel);
        Assert.areEqual(18, caseDto.etaMinutes);
        Assert.areEqual(1, AAA_MemberDashboardService.statusStep('Submitted'));
        Assert.areEqual(2, AAA_MemberDashboardService.statusStep('Assigned'));
        Assert.areEqual(4, AAA_MemberDashboardService.statusStep('Completed'));
        Assert.areEqual(0, AAA_MemberDashboardService.statusStep('New'));

        AAA_MemberDashboardService.RequestDTO older = AAA_MemberDashboardService.fromLead(new Lead(Status = 'Submitted'));
        older.submittedDate = Datetime.now().addDays(-3);
        caseDto.submittedDate = Datetime.now();
        AAA_MemberDashboardService.RequestDTO undated = AAA_MemberDashboardService.fromLead(new Lead());
        List<AAA_MemberDashboardService.RequestDTO> rows = new List<AAA_MemberDashboardService.RequestDTO>{ undated, older, caseDto };
        rows.sort();
        Assert.areEqual(caseDto, rows[0], 'Newest first');
        Assert.areEqual(undated, rows[2], 'Undated last');
        Assert.areEqual(0, caseDto.compareTo(caseDto));
    }

    @isTest
    static void dashboardListsSavedVehicles() {
        Account a = [SELECT Id FROM Account WHERE LastName = 'Miller' LIMIT 1];
        User u = [SELECT Id FROM User WHERE Username LIKE 'aaa.dash.agent%' LIMIT 1];
        insert new AAA_Vehicle__c(Name = '2021 Toyota RAV4', AAA_Member__c = a.Id, AAA_Year__c = '2021',
            AAA_Make__c = 'Toyota', AAA_Model__c = 'RAV4', AAA_Colour__c = 'Blue', AAA_Licence_Plate__c = '7KDL294');
        useMember('Miller', 'AAA Northern California');
        System.runAs(u) {
            Test.startTest();
            AAA_MemberDashboardService.DashboardDTO dto = AAA_MemberDashboardService.build();
            Test.stopTest();
            Assert.areEqual(1, dto.vehicles.size(), 'HFS1-223 saved vehicles');
            Assert.areEqual('2021 Toyota RAV4 \u00B7 Blue \u00B7 7KDL294', dto.vehicles[0]);
        }
    }

    @isTest
    static void roadsideCasesQueryIsScopedAndSafe() {
        Assert.areEqual(0, AAA_MemberRequestSelector.getRoadsideCases(null).size());
        Assert.areEqual(0, AAA_MemberRequestSelector.getQuoteLeads(null).size());
        Assert.areEqual(0, AAA_MemberRequestSelector.countQuoteLeads(null));
        Assert.isNull(AAA_MembershipSelector.getLatestForAccount(null));
        Account a = [SELECT Id FROM Account WHERE LastName = 'Miller' LIMIT 1];
        Assert.areEqual(0, AAA_MemberRequestSelector.getRoadsideCases(a.Id).size());
        AAA_MemberDashboardService.DashboardDTO dto = new AAA_MemberDashboardService.DashboardDTO();
        AAA_MemberDashboardService.applyMembership(dto, null);
        Assert.isNull(dto.membership);
        AAA_MemberDashboardService.applyHousehold(dto, null, a.Id);
        Assert.isTrue(dto.household.isEmpty());
    }

    @isTest
    static void membershipCarriesQrAndHouseholdExcludesSelf() {
        Account a = [SELECT Id FROM Account WHERE LastName = 'Miller' LIMIT 1];
        AAA_Membership__c m = [SELECT Id FROM AAA_Membership__c WHERE AAA_Primary_Member__c = :a.Id LIMIT 1];
        insert new List<AAA_Membership_Member__c>{
            new AAA_Membership_Member__c(AAA_Membership__c = m.Id, AAA_Member__c = a.Id, AAA_Member_Number__c = '4382120045778',
                AAA_Relationship__c = 'Primary', AAA_Active__c = true),
            new AAA_Membership_Member__c(AAA_Membership__c = m.Id, AAA_Member_Number__c = '4382120045779',
                AAA_Relationship__c = 'Child', AAA_Active__c = true)
        };
        useMember('Miller', 'AAA Northern California');
        Test.startTest();
        AAA_MemberDashboardService.DashboardDTO dto = AAA_MemberDashboardService.build();
        Test.stopTest();
        Assert.isFalse(dto.membership.qr.isEmpty(), 'HFS1-222 QR kept');
        Assert.areEqual(1, dto.household.size(), 'HFS1-222 household excludes the member');
        Assert.areEqual('4382120045779', dto.household[0].membershipNumber);
    }
}