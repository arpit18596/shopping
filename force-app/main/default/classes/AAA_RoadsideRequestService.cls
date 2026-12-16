/**
 * Reusable business logic for AAA roadside requests (HFS1-223).
 * Used by the portal (AAA_RoadsideRequestController, channel 'Portal') and designed for reuse by
 * the AI Assistant story (channel 'AI Assistant').
 *
 * Security model:
 *  - The member Account / Contact are always resolved server-side from UserInfo; never from the client.
 *  - Every read is user mode (selectors) and every insert is `as user`.
 *  - The only elevated operation is the single-field AAA_Free_Calls_Used__c increment on the running
 *    member's own membership (see MembershipCounter), because members have Read-only membership access.
 *
 * POC tier rules are hard-coded constants, as agreed in the design.
 */
public with sharing class AAA_RoadsideRequestService {
    public static final Integer CALLS_PER_YEAR = 4;
    public static final Map<String, Integer> TOW_MILES_BY_TIER = new Map<String, Integer>{
        'Classic' => 5, 'Plus' => 100, 'Premier' => 200
    };
    public static final Set<String> FREE_FUEL_TIERS = new Set<String>{ 'Plus', 'Premier' };
    public static final String RENEW_URL = 'https://www.aaa.com/renew';
    public static final String SUBMITTED = 'Submitted';
    public static final String ACTIVE = 'Active';
    public static final String CHANNEL_PORTAL = 'Portal';
    public static final String ORIGIN_COMMUNITY = 'Community';
    public static final Set<String> SERVICE_TYPES = new Set<String>{
        'Tow', 'Battery', 'Flat Tyre', 'Lockout', 'Fuel Delivery'
    };
    private static final String SEPARATOR = ' \u00B7 ';
    private static final Pattern PHONE_PATTERN = Pattern.compile('^\\+?[0-9 ()./-]{7,25}$');
    private static final Pattern YEAR_PATTERN = Pattern.compile('^(19|20)[0-9]{2}$');

    /** Test seam: lets tests supply the member context without a portal-licensed user. */
    @TestVisible
    private static MemberContext contextOverride;

    // ---------------------------------------------------------------- DTOs

    public class MemberContext {
        public Id accountId;
        public Id contactId;
        public String phone;
    }

    public class VehicleDTO {
        @AuraEnabled public String id;
        @AuraEnabled public String label;
        @AuraEnabled public String year;
        @AuraEnabled public String make;
        @AuraEnabled public String model;
        @AuraEnabled public String colour;
        @AuraEnabled public String plate;
    }

    public class FormContextDTO {
        @AuraEnabled public Boolean hasMembership = false;
        @AuraEnabled public Boolean isActive = false;
        @AuraEnabled public String membershipStatus;
        @AuraEnabled public String renewUrl = RENEW_URL;
        @AuraEnabled public String tier;
        @AuraEnabled public Integer callsAllowed = CALLS_PER_YEAR;
        @AuraEnabled public Integer callsRemaining = 0;
        @AuraEnabled public String callsLabel;
        @AuraEnabled public Boolean noCallsLeft = true;
        @AuraEnabled public Integer towMiles = 0;
        @AuraEnabled public Boolean freeFuel = false;
        @AuraEnabled public String phone;
        @AuraEnabled public List<VehicleDTO> vehicles = new List<VehicleDTO>();
    }

    public class SubmitRequestDTO {
        @AuraEnabled public String serviceType;
        @AuraEnabled public String vehicleId;
        @AuraEnabled public VehicleDTO newVehicle;
        @AuraEnabled public String locationText;
        @AuraEnabled public Decimal latitude;
        @AuraEnabled public Decimal longitude;
        @AuraEnabled public String contactPhone;
    }

    public class RequestDTO {
        @AuraEnabled public String id;
        @AuraEnabled public String requestNumber;
        @AuraEnabled public String serviceType;
        @AuraEnabled public String status;
        @AuraEnabled public Integer statusStep;
        @AuraEnabled public String technician;
        @AuraEnabled public Integer etaMinutes;
        @AuraEnabled public String vehicleDescription;
        @AuraEnabled public String location;
        @AuraEnabled public String phone;
        @AuraEnabled public Boolean chargesApply;
        @AuraEnabled public Datetime submittedDate;
    }

    /** Raised when the running user has no linked member Contact/Person Account (e.g. an internal admin). */
    public static final String CODE_NO_MEMBER = 'NO_MEMBER';

    public class RoadsideException extends Exception {
        public String code;

        public RoadsideException(String code, String message) {
            this(message);
            this.code = code;
        }
    }

    // ---------------------------------------------------------------- Form context

    /** Everything the form needs: eligibility, entitlements, profile phone and saved vehicles. */
    public static FormContextDTO getFormContext() {
        MemberContext ctx = requireContext();
        FormContextDTO dto = new FormContextDTO();
        dto.phone = ctx.phone;
        applyMembership(dto, AAA_MembershipSelector.getLatestForAccount(ctx.accountId));
        for (AAA_Vehicle__c v : AAA_VehicleSelector.getActiveForAccount(ctx.accountId)) {
            dto.vehicles.add(toVehicleDto(v));
        }
        return dto;
    }

    @TestVisible
    private static void applyMembership(FormContextDTO dto, AAA_Membership__c m) {
        dto.callsLabel = '0 of ' + CALLS_PER_YEAR + ' left';
        if (m == null) {
            return;
        }
        dto.hasMembership = true;
        dto.membershipStatus = m.AAA_Status__c;
        dto.isActive = m.AAA_Status__c == ACTIVE;
        dto.tier = m.AAA_Tier__c;
        dto.callsRemaining = remainingCalls(m);
        dto.noCallsLeft = dto.callsRemaining == 0;
        dto.callsLabel = dto.callsRemaining + ' of ' + CALLS_PER_YEAR + ' left';
        dto.towMiles = towMiles(m);
        dto.freeFuel = FREE_FUEL_TIERS.contains(m.AAA_Tier__c);
    }

    /** Free calls left this membership year, floored at 0 and capped at the POC allowance. */
    @TestVisible
    private static Integer remainingCalls(AAA_Membership__c m) {
        if (m == null || m.AAA_Free_Calls_Remaining__c == null) {
            return 0;
        }
        Integer remaining = m.AAA_Free_Calls_Remaining__c.intValue();
        return Math.max(0, Math.min(CALLS_PER_YEAR, remaining));
    }

    @TestVisible
    private static Integer towMiles(AAA_Membership__c m) {
        if (m.AAA_Tow_Miles_Covered__c != null && m.AAA_Tow_Miles_Covered__c > 0) {
            return m.AAA_Tow_Miles_Covered__c.intValue();
        }
        Integer fallback = TOW_MILES_BY_TIER.get(m.AAA_Tier__c);
        return fallback == null ? 0 : fallback;
    }

    // ---------------------------------------------------------------- Submit

    /** Single-request entry point; delegates to the bulk method. */
    public static AAA_PortalResponse submitRequest(SubmitRequestDTO req, String channel) {
        return submitRequests(new List<SubmitRequestDTO>{ req }, channel)[0];
    }

    /**
     * Validates, checks eligibility, creates vehicles + Cases and uses up free calls in one
     * rollback-safe unit. Returns one coded response per request, in input order.
     */
    public static List<AAA_PortalResponse> submitRequests(List<SubmitRequestDTO> requests, String channel) {
        List<AAA_PortalResponse> results = new List<AAA_PortalResponse>();
        if (requests == null || requests.isEmpty()) {
            return results;
        }
        String via = String.isBlank(channel) ? CHANNEL_PORTAL : channel;
        MemberContext ctx = resolveContext();
        AAA_Membership__c membership = ctx == null || ctx.accountId == null
            ? null : AAA_MembershipSelector.getLatestForAccount(ctx.accountId);

        // 1-3: validation, eligibility and vehicle ownership, without DML.
        Map<Integer, AAA_Vehicle__c> savedVehicles = new Map<Integer, AAA_Vehicle__c>();
        List<Integer> accepted = new List<Integer>();
        for (Integer i = 0; i < requests.size(); i++) {
            AAA_PortalResponse outcome = precheck(requests[i], ctx, membership, savedVehicles, i);
            results.add(outcome);
            if (outcome == null) {
                accepted.add(i);
            }
        }
        if (accepted.isEmpty()) {
            return results;
        }

        // 4: create the records together.
        Savepoint sp = Database.setSavepoint();
        try {
            Map<Integer, AAA_Vehicle__c> newVehicles = new Map<Integer, AAA_Vehicle__c>();
            for (Integer i : accepted) {
                if (!savedVehicles.containsKey(i)) {
                    newVehicles.put(i, buildVehicle(requests[i].newVehicle, ctx.accountId));
                }
            }
            if (!newVehicles.isEmpty()) {
                insert as user newVehicles.values();
            }

            Database.DMLOptions options = new Database.DMLOptions();
            options.assignmentRuleHeader.useDefaultRule = true;
            Integer remaining = remainingCalls(membership);
            Map<Integer, Case> cases = new Map<Integer, Case>();
            for (Integer i : accepted) {
                AAA_Vehicle__c vehicle = savedVehicles.containsKey(i) ? savedVehicles.get(i) : newVehicles.get(i);
                Case c = buildCase(requests[i], vehicle, ctx, membership, via, remaining == 0);
                c.setOptions(options);
                cases.put(i, c);
                remaining = Math.max(0, remaining - 1);
            }
            insert as user cases.values();

            // AC13: each request uses up one free call on the member's own membership.
            new MembershipCounter().increment(membership.Id, ctx.accountId, accepted.size());

            Map<Id, RequestDTO> created = new Map<Id, RequestDTO>();
            for (Case c : AAA_RoadsideRequestSelector.getCreated(new Map<Id, Case>(cases.values()).keySet(), ctx.accountId)) {
                created.put(c.Id, toRequestDto(c));
            }
            for (Integer i : accepted) {
                Case c = cases.get(i);
                RequestDTO dto = created.containsKey(c.Id) ? created.get(c.Id) : fallbackDto(c);
                results[i] = AAA_PortalResponse.ok(
                    AAA_PortalResponse.CODE_SUCCESS,
                    'Help is on the way.',
                    JSON.serialize(new Map<String, Object>{
                        'caseId' => dto.id, 'requestNumber' => dto.requestNumber, 'status' => dto.status,
                        'chargesApply' => c.AAA_Charges_Apply__c
                    })
                );
            }
        } catch (Exception e) {
            Database.rollback(sp);
            System.debug(LoggingLevel.ERROR, 'AAA roadside submit failed: ' + e.getTypeName() + ' ' + e.getMessage());
            for (Integer i : accepted) {
                results[i] = AAA_PortalResponse.fail(
                    AAA_PortalResponse.CODE_UNEXPECTED,
                    'We could not send your request. Please try again or call us.'
                );
            }
        }
        return results;
    }

    /** Returns null when the request may proceed; otherwise the coded failure. */
    private static AAA_PortalResponse precheck(
        SubmitRequestDTO req, MemberContext ctx, AAA_Membership__c membership,
        Map<Integer, AAA_Vehicle__c> savedVehicles, Integer index
    ) {
        if (ctx == null || ctx.accountId == null) {
            return AAA_PortalResponse.fail(AAA_PortalResponse.CODE_ACCESS_DENIED, 'Sign in as a member to request roadside help.');
        }
        Map<String, String> errors = validate(req);
        if (!errors.isEmpty()) {
            AAA_PortalResponse r = AAA_PortalResponse.fail(AAA_PortalResponse.CODE_VALIDATION, 'Please fill in the highlighted details.');
            r.payload = JSON.serialize(errors);
            return r;
        }
        if (membership == null || membership.AAA_Status__c != ACTIVE) {
            AAA_PortalResponse r = AAA_PortalResponse.fail(
                AAA_PortalResponse.CODE_NOT_ACTIVE,
                'An Active membership is needed to request roadside help.'
            );
            r.payload = JSON.serialize(new Map<String, String>{ 'renewUrl' => RENEW_URL });
            return r;
        }
        if (String.isNotBlank(req.vehicleId)) {
            AAA_Vehicle__c owned = AAA_VehicleSelector.getByIdForAccount(toId(req.vehicleId), ctx.accountId);
            if (owned == null) {
                return AAA_PortalResponse.fail(AAA_PortalResponse.CODE_ACCESS_DENIED, 'That vehicle is not on your profile.');
            }
            savedVehicles.put(index, owned);
        }
        return null;
    }

    /** Field key to message for every missing or invalid detail (AC3-AC6, AC14). */
    @TestVisible
    private static Map<String, String> validate(SubmitRequestDTO req) {
        Map<String, String> errors = new Map<String, String>();
        if (req == null) {
            errors.put('form', 'Request details are missing.');
            return errors;
        }
        if (String.isBlank(req.serviceType) || !SERVICE_TYPES.contains(req.serviceType)) {
            errors.put('serviceType', 'Choose a service type.');
        }
        if (String.isNotBlank(req.vehicleId)) {
            if (toId(req.vehicleId) == null) {
                errors.put('vehicle', 'Choose one of your vehicles.');
            }
        } else if (req.newVehicle == null) {
            errors.put('vehicle', 'Choose a saved vehicle or add a new one.');
        } else {
            VehicleDTO v = req.newVehicle;
            if (String.isBlank(v.year) || !YEAR_PATTERN.matcher(v.year.trim()).matches()) {
                errors.put('year', 'Enter a 4-digit vehicle year, for example 2021.');
            }
            putIfBlank(errors, 'make', v.make, 'Enter the make.', 40);
            putIfBlank(errors, 'model', v.model, 'Enter the model.', 40);
            putIfBlank(errors, 'colour', v.colour, 'Enter the colour.', 30);
            putIfBlank(errors, 'plate', v.plate, 'Enter the licence plate.', 15);
        }
        if (String.isBlank(req.locationText)) {
            errors.put('location', 'Tell us where you are.');
        } else if (req.locationText.trim().length() > 255) {
            errors.put('location', 'Keep the location under 255 characters.');
        }
        if ((req.latitude == null) != (req.longitude == null)
            || (req.latitude != null && (Math.abs(req.latitude) > 90 || Math.abs(req.longitude) > 180))) {
            errors.put('location', 'We could not read your current location. Please type the address.');
        }
        if (String.isBlank(req.contactPhone)) {
            errors.put('contactPhone', 'Enter a contact phone number.');
        } else if (!PHONE_PATTERN.matcher(req.contactPhone.trim()).matches()) {
            errors.put('contactPhone', 'Enter a valid phone number.');
        }
        return errors;
    }

    private static void putIfBlank(Map<String, String> errors, String key, String value, String message, Integer maxLength) {
        if (String.isBlank(value)) {
            errors.put(key, message);
        } else if (value.trim().length() > maxLength) {
            errors.put(key, 'Use at most ' + maxLength + ' characters.');
        }
    }

    @TestVisible
    private static AAA_Vehicle__c buildVehicle(VehicleDTO v, Id accountId) {
        String plate = v.plate.trim().toUpperCase().replaceAll('\\s+', '');
        AAA_Vehicle__c rec = new AAA_Vehicle__c(
            AAA_Member__c = accountId,
            AAA_Year__c = v.year.trim(),
            AAA_Make__c = v.make.trim(),
            AAA_Model__c = v.model.trim(),
            AAA_Colour__c = v.colour.trim(),
            AAA_Licence_Plate__c = plate.left(15),
            AAA_Active__c = true
        );
        rec.Name = (rec.AAA_Year__c + ' ' + rec.AAA_Make__c + ' ' + rec.AAA_Model__c).left(80);
        return rec;
    }

    private static Case buildCase(
        SubmitRequestDTO req, AAA_Vehicle__c vehicle, MemberContext ctx,
        AAA_Membership__c membership, String via, Boolean chargesApply
    ) {
        String description = describeVehicle(vehicle);
        Case c = new Case(
            RecordTypeId = AAA_MemberRequestSelector.roadsideRecordTypeId(),
            AccountId = ctx.accountId,
            ContactId = ctx.contactId,
            AAA_Membership__c = membership.Id,
            AAA_Service_Type__c = req.serviceType,
            AAA_Vehicle__c = vehicle.Id,
            AAA_Vehicle_Description__c = description.left(255),
            AAA_Location_Address__c = req.locationText.trim().left(255),
            AAA_Contact_Phone__c = req.contactPhone.trim(),
            Status = SUBMITTED,
            Origin = ORIGIN_COMMUNITY,
            AAA_Submitted_Via__c = via,
            AAA_Charges_Apply__c = chargesApply,
            Subject = ('Roadside \u2013 ' + req.serviceType + ' \u2013 ' + description).left(255)
        );
        if (req.latitude != null && req.longitude != null) {
            c.AAA_Breakdown_Location__Latitude__s = req.latitude;
            c.AAA_Breakdown_Location__Longitude__s = req.longitude;
        }
        return c;
    }

    /** Vehicle snapshot, e.g. "2021 Toyota RAV4 · Blue · 7KDL294". Shared with the dashboard. */
    public static String describeVehicle(AAA_Vehicle__c v) {
        if (v == null) {
            return '';
        }
        List<String> parts = new List<String>();
        String name = String.join(new List<String>{ nz(v.AAA_Year__c), nz(v.AAA_Make__c), nz(v.AAA_Model__c) }, ' ')
            .normalizeSpace();
        parts.add(String.isBlank(name) ? nz(v.Name) : name);
        if (String.isNotBlank(v.AAA_Colour__c)) {
            parts.add(v.AAA_Colour__c);
        }
        if (String.isNotBlank(v.AAA_Licence_Plate__c)) {
            parts.add(v.AAA_Licence_Plate__c);
        }
        return String.join(parts, SEPARATOR);
    }

    private static VehicleDTO toVehicleDto(AAA_Vehicle__c v) {
        VehicleDTO dto = new VehicleDTO();
        dto.id = v.Id;
        dto.label = describeVehicle(v);
        dto.year = v.AAA_Year__c;
        dto.make = v.AAA_Make__c;
        dto.model = v.AAA_Model__c;
        dto.colour = v.AAA_Colour__c;
        dto.plate = v.AAA_Licence_Plate__c;
        return dto;
    }

    // ---------------------------------------------------------------- Tracker

    /** One of the member's own roadside requests, or null when not theirs (AC16-AC18, AC20). */
    public static RequestDTO getRequest(Id caseId) {
        MemberContext ctx = requireContext();
        Case c = AAA_RoadsideRequestSelector.getForMember(caseId, ctx.accountId);
        return c == null ? null : toRequestDto(c);
    }

    @TestVisible
    private static RequestDTO toRequestDto(Case c) {
        RequestDTO dto = new RequestDTO();
        dto.id = c.Id;
        dto.requestNumber = c.AAA_Request_Number__c;
        dto.serviceType = c.AAA_Service_Type__c;
        dto.status = c.Status;
        dto.statusStep = statusStep(c.Status);
        dto.technician = c.AAA_Technician_Name__c;
        dto.etaMinutes = c.AAA_ETA_Minutes__c == null ? null : c.AAA_ETA_Minutes__c.intValue();
        dto.vehicleDescription = c.AAA_Vehicle_Description__c;
        dto.location = c.AAA_Location_Address__c;
        dto.phone = c.AAA_Contact_Phone__c;
        dto.chargesApply = c.AAA_Charges_Apply__c;
        dto.submittedDate = c.CreatedDate;
        return dto;
    }

    private static RequestDTO fallbackDto(Case c) {
        RequestDTO dto = new RequestDTO();
        dto.id = c.Id;
        dto.status = SUBMITTED;
        return dto;
    }

    /** Tracker index, same mapping as the dashboard: Submitted=1, Assigned=2, En Route=3, Completed=4. */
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

    // ---------------------------------------------------------------- Helpers

    private static MemberContext requireContext() {
        MemberContext ctx = resolveContext();
        if (ctx == null || ctx.accountId == null) {
            throw new RoadsideException(CODE_NO_MEMBER, 'No member is associated with this user.');
        }
        return ctx;
    }

    private static MemberContext resolveContext() {
        if (Test.isRunningTest() && contextOverride != null) {
            return contextOverride;
        }
        return new SelfReader().read(UserInfo.getUserId());
    }

    private static Id toId(String value) {
        try {
            return String.isBlank(value) ? null : Id.valueOf(value);
        } catch (Exception e) {
            return null;
        }
    }

    private static String nz(String value) {
        return value == null ? '' : value;
    }

    /**
     * Reads ONLY the running user's own User/Contact/Person Account row (Id from UserInfo):
     * Customer Community Login users may lack FLS on Contact.AccountId and the account phones.
     */
    private without sharing class SelfReader {
        public MemberContext read(Id userId) {
            List<User> rows = [
                SELECT Id, ContactId, Contact.AccountId, Contact.Account.PersonMobilePhone,
                    Contact.Account.Phone, Contact.MobilePhone, Contact.Phone
                FROM User
                WHERE Id = :userId
                WITH SYSTEM_MODE
                LIMIT 1
            ];
            if (rows.isEmpty() || rows[0].ContactId == null) {
                return null;
            }
            User u = rows[0];
            MemberContext ctx = new MemberContext();
            ctx.accountId = u.Contact.AccountId;
            ctx.contactId = u.ContactId;
            ctx.phone = firstNonBlank(new List<String>{
                u.Contact.Account?.PersonMobilePhone, u.Contact.Account?.Phone, u.Contact.MobilePhone, u.Contact.Phone
            });
            return ctx;
        }

        private String firstNonBlank(List<String> values) {
            for (String v : values) {
                if (String.isNotBlank(v)) {
                    return v;
                }
            }
            return null;
        }
    }

    /**
     * Members have Read-only access to their membership. This narrowly elevated counter updates
     * ONLY AAA_Free_Calls_Used__c, ONLY on the membership resolved server-side for the running
     * member's own Account.
     */
    private without sharing class MembershipCounter {
        public void increment(Id membershipId, Id accountId, Integer calls) {
            List<AAA_Membership__c> rows = [
                SELECT Id, AAA_Free_Calls_Used__c
                FROM AAA_Membership__c
                WHERE Id = :membershipId AND AAA_Primary_Member__c = :accountId
                WITH SYSTEM_MODE
                LIMIT 1
                FOR UPDATE
            ];
            if (rows.isEmpty()) {
                throw new RoadsideException('Membership not found for member.');
            }
            AAA_Membership__c m = new AAA_Membership__c(
                Id = rows[0].Id,
                AAA_Free_Calls_Used__c = (rows[0].AAA_Free_Calls_Used__c == null ? 0 : rows[0].AAA_Free_Calls_Used__c) + calls
            );
            update as system m;
        }
    }
}
