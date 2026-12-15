/**
 * Signed-in member entry points for aaaRoadsideRequest (HFS1-223). Guests are refused.
 * Thin layer: every call delegates to AAA_RoadsideRequestService. Nothing is cacheable so
 * membership, call counts and tracker values are always current (AC18).
 */
public with sharing class AAA_RoadsideRequestController {

    @AuraEnabled
    public static AAA_RoadsideRequestService.FormContextDTO getFormContext() {
        refuseGuests();
        try {
            return AAA_RoadsideRequestService.getFormContext();
        } catch (AAA_RoadsideRequestService.RoadsideException e) {
            if (e.code == AAA_RoadsideRequestService.CODE_NO_MEMBER) {
                AuraHandledException noMember = new AuraHandledException(AAA_RoadsideRequestService.CODE_NO_MEMBER);
                noMember.setMessage(AAA_RoadsideRequestService.CODE_NO_MEMBER);
                throw noMember;
            }
            System.debug(LoggingLevel.WARN, 'AAA roadside form context failed: ' + e.getTypeName());
            throw new AuraHandledException('We could not load the roadside form. Please try again.');
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'AAA roadside form context failed: ' + e.getTypeName());
            throw new AuraHandledException('We could not load the roadside form. Please try again.');
        }
    }

    @AuraEnabled
    public static AAA_PortalResponse submitRequest(String requestJson) {
        if (UserInfo.getUserType() == 'Guest') {
            return AAA_PortalResponse.fail(AAA_PortalResponse.CODE_ACCESS_DENIED, 'Sign in to request roadside help.');
        }
        AAA_RoadsideRequestService.SubmitRequestDTO req;
        try {
            req = (AAA_RoadsideRequestService.SubmitRequestDTO) JSON.deserialize(
                requestJson, AAA_RoadsideRequestService.SubmitRequestDTO.class
            );
        } catch (Exception e) {
            return AAA_PortalResponse.fail(AAA_PortalResponse.CODE_VALIDATION, 'Please check the request details.');
        }
        return AAA_RoadsideRequestService.submitRequest(req, AAA_RoadsideRequestService.CHANNEL_PORTAL);
    }

    @AuraEnabled
    public static AAA_RoadsideRequestService.RequestDTO getRequest(Id caseId) {
        refuseGuests();
        AAA_RoadsideRequestService.RequestDTO dto;
        try {
            dto = AAA_RoadsideRequestService.getRequest(caseId);
        } catch (Exception e) {
            System.debug(LoggingLevel.WARN, 'AAA roadside tracker failed: ' + e.getTypeName());
            throw new AuraHandledException('We could not load this request. Please try again.');
        }
        if (dto == null) {
            throw new AuraHandledException('We could not find that request.');
        }
        return dto;
    }

    private static void refuseGuests() {
        if (UserInfo.getUserType() == 'Guest') {
            throw new AuraHandledException(AAA_PortalResponse.CODE_ACCESS_DENIED);
        }
    }
}
