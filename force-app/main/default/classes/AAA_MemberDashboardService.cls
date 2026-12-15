/**
 * Builds the member home dashboard DTO for the signed-in member (AC14-AC19).
 * Every read is keyed by the Account Id derived from UserInfo.getUserId();
 * nothing is accepted from the client. Each section degrades independently.
 */
public with sharing class AAA_MemberDashboardService {
    public static final String DEFAULT_CLUB = 'AAA';

    /** Test seam: lets tests supply the member context without a portal-licensed user. */
    @TestVisible
    private static MemberContext contextOverride;

    public class DashboardDTO {
        @AuraEnabled public String firstName;
        @AuraEnabled public String fullName;
        @AuraEnabled public String initials;
        @AuraEnabled public String clubName;
        @AuraEnabled public MembershipDTO membership;
        @AuraEnabled public FreeCallsDTO freeCalls;
        @AuraEnabled public Integer towMiles;
        @AuraEnabled public List<HouseholdDTO> household = new List<HouseholdDTO>();
        @AuraEnabled public List<String> vehicles = new List<String>();
        @AuraEnabled public List<RequestDTO> requests = new List<RequestDTO>();
        @AuraEnabled public Integer quoteCount = 0;
    }

    public class MembershipDTO {
        @AuraEnabled public String membershipNumber;
        @AuraEnabled public String tier;
        @AuraEnabled public String status;
        @AuraEnabled public Date since;
        @AuraEnabled public Date expiry;
        @AuraEnabled public Boolean isActive;
        @AuraEnabled public List<String> qr = new List<String>();
    }

    public class FreeCallsDTO {
        @AuraEnabled public Integer allowed;
        @AuraEnabled public Integer remaining;
        @AuraEnabled public String label;
    }

    public class HouseholdDTO {
        @AuraEnabled public String name;
        @AuraEnabled public String membershipNumber;
    }

    public class RequestDTO implements Comparable {
        @AuraEnabled public String id;
        @AuraEnabled public String type;
        @AuraEnabled public String typeLabel;
        @AuraEnabled public String requestNumber;
        @AuraEnabled public Datetime submittedDate;
        @AuraEnabled public String status;
        @AuraEnabled public Integer statusStep;
        @AuraEnabled public String technician;
        @AuraEnabled public Integer etaMinutes;
        @AuraEnabled public String via;

        public Integer compareTo(Object other) {
            RequestDTO that = (RequestDTO) other;
            if (this.submittedDate == that.submittedDate) {
                return 0;
            }
            if (this.submittedDate == null) {
                return 1;
            }
            if (that.submittedDate == null) {
                return -1;
            }
            return this.submittedDate > that.submittedDate ? -1 : 1;
        }
    }

    /** Identity of the signed-in member, resolved server-side. */
    public class MemberContext {
        public Id accountId;
        public String firstName;
        public String lastName;
        public String clubName;
    }

    public static DashboardDTO build() {
        MemberContext ctx = resolveContext();
        if (ctx == null || ctx.accountId == null) {
            throw new DashboardException('No member is associated with this user.');
        }
        DashboardDTO dto = new DashboardDTO();
        dto.firstName = ctx.firstName;
        dto.fullName = String.join(new List<String>{ nz(ctx.firstName), nz(ctx.lastName) }, ' ').trim();
        dto.initials = (nz(ctx.firstName).left(1) + nz(ctx.lastName).left(1)).toUpperCase();
        dto.clubName = String.isBlank(ctx.clubName) ? DEFAULT_CLUB : ctx.clubName;

        try {
            AAA_Membership__c m = AAA_MembershipSelector.getLatestForAccount(ctx.accountId);
            applyMembership(dto, m);
            applyHousehold(dto, m, ctx.accountId);
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'AAA dashboard membership section failed: ' + e.getTypeName());
        }

        List<RequestDTO> merged = new List<RequestDTO>();
        try {
            for (Case c : AAA_MemberRequestSelector.getRoadsideCases(ctx.accountId)) {
                merged.add(fromCase(c));
            }
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'AAA dashboard case section failed: ' + e.getTypeName());
        }
        try {
            for (Lead l : AAA_MemberRequestSelector.getQuoteLeads(ctx.accountId)) {
                merged.add(fromLead(l));
            }
            dto.quoteCount = AAA_MemberRequestSelector.countQuoteLeads(ctx.accountId);
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'AAA dashboard quote section failed: ' + e.getTypeName());
        }
        merged.sort();
        while (merged.size() > AAA_MemberRequestSelector.PANEL_LIMIT) {
            merged.remove(merged.size() - 1);
        }
        dto.requests = merged;
        // Enhancement: saved vehicles for the roadside quick start (HFS1-223)
        try {
            for (AAA_Vehicle__c v : AAA_VehicleSelector.getActiveForAccount(ctx.accountId)) {
                dto.vehicles.add(AAA_RoadsideRequestService.describeVehicle(v));
            }
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'AAA dashboard vehicle section failed: ' + e.getTypeName());
        }
        return dto;
    }

    @TestVisible
    private static void applyMembership(DashboardDTO dto, AAA_Membership__c m) {
        if (m == null) {
            return;
        }
        MembershipDTO md = new MembershipDTO();
        md.membershipNumber = m.AAA_Membership_Number__c;
        md.tier = m.AAA_Tier__c;
        md.status = m.AAA_Status__c;
        md.since = m.AAA_Member_Since__c;
        md.expiry = m.AAA_Expiry_Date__c;
        md.isActive = m.AAA_Status__c == 'Active';
        try {
            if (String.isNotBlank(m.AAA_Membership_Number__c) && m.AAA_Membership_Number__c.isNumeric()) {
                md.qr = AAA_QrCodeEncoder.encode(m.AAA_Membership_Number__c);
            }
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'AAA dashboard QR failed: ' + e.getTypeName());
        }
        dto.membership = md;

        FreeCallsDTO fc = new FreeCallsDTO();
        fc.allowed = m.AAA_Free_Calls_Allowed__c == null ? 0 : m.AAA_Free_Calls_Allowed__c.intValue();
        fc.remaining = m.AAA_Free_Calls_Remaining__c == null ? 0 : m.AAA_Free_Calls_Remaining__c.intValue();
        fc.label = fc.remaining + ' of ' + fc.allowed + ' left';
        dto.freeCalls = fc;
        dto.towMiles = m.AAA_Tow_Miles_Covered__c == null ? 0 : m.AAA_Tow_Miles_Covered__c.intValue();
    }

    /** Other active household members on the membership (HFS1-222 AC9); degrades to empty. */
    @TestVisible
    private static void applyHousehold(DashboardDTO dto, AAA_Membership__c m, Id accountId) {
        if (m == null) {
            return;
        }
        try {
            for (AAA_Membership_Member__c hm : AAA_MembershipMemberSelector.getActiveForMembership(m.Id)) {
                if (AAA_MyCardService.isSelf(hm, accountId, m.AAA_Membership_Number__c)) {
                    continue;
                }
                HouseholdDTO h = new HouseholdDTO();
                h.name = hm.AAA_Member_Name__c;
                h.membershipNumber = hm.AAA_Member_Number__c;
                dto.household.add(h);
            }
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'AAA dashboard household section failed: ' + e.getTypeName());
        }
    }

    @TestVisible
    private static RequestDTO fromCase(Case c) {
        RequestDTO r = new RequestDTO();
        r.id = c.Id;
        r.type = 'Roadside';
        r.requestNumber = c.AAA_Request_Number__c;
        r.typeLabel = String.isBlank(c.AAA_Service_Type__c) ? 'Roadside assistance' : c.AAA_Service_Type__c;
        r.submittedDate = c.CreatedDate;
        r.status = c.Status;
        r.statusStep = statusStep(c.Status);
        r.technician = c.AAA_Technician_Name__c;
        r.etaMinutes = c.AAA_ETA_Minutes__c == null ? null : c.AAA_ETA_Minutes__c.intValue();
        r.via = c.AAA_Submitted_Via__c;
        return r;
    }

    @TestVisible
    private static RequestDTO fromLead(Lead l) {
        RequestDTO r = new RequestDTO();
        r.id = l.Id;
        r.type = 'Insurance';
        r.requestNumber = l.AAA_Quote_Number__c;
        r.typeLabel = 'Car insurance quote';
        r.submittedDate = l.CreatedDate;
        r.status = l.Status;
        r.statusStep = 0;
        return r;
    }

    /** Tracker index: Submitted=1, Assigned=2, En Route=3, Completed=4; 0 when unknown. */
    @TestVisible
    private static Integer statusStep(String status) {
        switch on status {
            when 'Submitted' { return 1; }
            when 'Assigned' { return 2; }
            when 'En Route' { return 3; }
            when 'Completed' { return 4; }
            when else { return 0; }
        }
    }

    private static MemberContext resolveContext() {
        if (Test.isRunningTest() && contextOverride != null) {
            return contextOverride;
        }
        return new SelfReader().read(UserInfo.getUserId());
    }

    private static String nz(String value) {
        return value == null ? '' : value;
    }

    public class DashboardException extends Exception {}

    /**
     * Reads ONLY the running user's own User/Contact row (Id from UserInfo) to derive
     * the member Account and club name; Customer Community Login users may lack FLS on
     * Contact.AccountId and the club lookup.
     */
    private without sharing class SelfReader {
        public MemberContext read(Id userId) {
            List<User> rows = [
                SELECT Id, FirstName, LastName, ContactId, Contact.AccountId,
                    Contact.AAA_Regional_Club__r.Name
                FROM User
                WHERE Id = :userId
                WITH SYSTEM_MODE
                LIMIT 1
            ];
            if (rows.isEmpty() || rows[0].ContactId == null) {
                return null;
            }
            MemberContext ctx = new MemberContext();
            ctx.accountId = rows[0].Contact.AccountId;
            ctx.firstName = rows[0].FirstName;
            ctx.lastName = rows[0].LastName;
            ctx.clubName = rows[0].Contact.AAA_Regional_Club__r?.Name;
            return ctx;
        }
    }
}