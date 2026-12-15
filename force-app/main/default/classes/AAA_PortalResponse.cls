/**
 * Uniform response returned to every AAA member portal UI call.
 * Only coded, user-safe messages are ever placed in this object; no record data
 * is returned to guest callers.
 */
public with sharing class AAA_PortalResponse {
    public static final String CODE_REGISTERED = 'REGISTERED';
    public static final String CODE_VALIDATION = 'VALIDATION';
    public static final String CODE_NO_MATCH = 'NO_MATCH';
    public static final String CODE_ALREADY_REGISTERED = 'ALREADY_REGISTERED';
    public static final String CODE_CONFIG = 'CONFIG';
    public static final String CODE_UNEXPECTED = 'UNEXPECTED';
    public static final String CODE_SUCCESS = 'SUCCESS';
    public static final String CODE_INVALID = 'INVALID';
    public static final String CODE_LOCKED = 'LOCKED';
    public static final String CODE_EMAIL_NOT_VERIFIED = 'EMAIL_NOT_VERIFIED';
    public static final String CODE_RESENT = 'RESENT';
    public static final String CODE_ACCESS_DENIED = 'ACCESS_DENIED';
    // Enhancement: roadside eligibility outcome (HFS1-223)
    public static final String CODE_NOT_ACTIVE = 'NOT_ACTIVE';

    @AuraEnabled public Boolean success { get; set; }
    @AuraEnabled public String code { get; set; }
    @AuraEnabled public String message { get; set; }
    @AuraEnabled public String payload { get; set; }

    public static AAA_PortalResponse ok(String code, String message, String payload) {
        AAA_PortalResponse response = new AAA_PortalResponse();
        response.success = true;
        response.code = code;
        response.message = message;
        response.payload = payload;
        return response;
    }

    public static AAA_PortalResponse fail(String code, String message) {
        AAA_PortalResponse response = new AAA_PortalResponse();
        response.success = false;
        response.code = code;
        response.message = message;
        return response;
    }
}