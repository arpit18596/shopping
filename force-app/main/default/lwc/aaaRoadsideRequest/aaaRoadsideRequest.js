import { LightningElement, api, wire } from 'lwc';
import { CurrentPageReference, NavigationMixin } from 'lightning/navigation';
import getFormContext from '@salesforce/apex/AAA_RoadsideRequestController.getFormContext';
import submitRequest from '@salesforce/apex/AAA_RoadsideRequestController.submitRequest';
import getRequest from '@salesforce/apex/AAA_RoadsideRequestController.getRequest';

const SERVICES = [
    { key: 'Tow', label: 'Tow', icon: 'utility:truck' },
    { key: 'Battery', label: 'Battery', icon: 'utility:power' },
    { key: 'Flat Tyre', label: 'Flat tyre', icon: 'utility:record' },
    { key: 'Lockout', label: 'Lockout', icon: 'utility:lock' },
    { key: 'Fuel Delivery', label: 'Fuel', icon: 'utility:fuel' }
];
const STEPS = ['Submitted', 'Assigned', 'En Route', 'Completed'];
const NEW_VEHICLE = '__new__';
const DEFAULT_RENEW_URL = 'https://www.aaa.com/renew';
const NEW_VEHICLE_FIELDS = ['year', 'make', 'model', 'colour', 'plate'];
const NO_MEMBER = 'NO_MEMBER';

export default class AaaRoadsideRequest extends NavigationMixin(LightningElement) {
    @api renewUrl = DEFAULT_RENEW_URL;

    mode = 'loading'; // loading | form | confirmation | tracker | error | noMember
    context;
    loadError;
    pageState = {};
    started = false;
    stateApplied = false;

    // form state
    serviceType;
    vehicleChoice;
    newVehicle = { year: '', make: '', model: '', colour: '', plate: '' };
    locationText = '';
    latitude;
    longitude;
    locating = false;
    locationNote;
    contactPhone = '';
    serviceError;
    vehicleError;
    formError;
    submitting = false;

    // confirmation / tracker state
    confirmation;
    request;
    refreshing = false;

    /** Page state only: the quick start's c__ params and the tracker's c__requestId. Apex is called imperatively. */
    @wire(CurrentPageReference)
    handlePageReference(ref) {
        this.pageState = (ref && ref.state) || {};
        if (!this.started) {
            this.start();
        } else if (this.pageState.c__requestId && (!this.request || this.request.id !== this.pageState.c__requestId)) {
            this.loadRequest(this.pageState.c__requestId);
        }
    }

    connectedCallback() {
        // Normally the page reference arrives first; fall back if it does not.
        Promise.resolve().then(() => {
            if (!this.started) {
                this.start();
            }
        });
    }

    start() {
        this.started = true;
        this.init();
    }

    async init() {
        const requestId = this.pageState.c__requestId;
        if (requestId) {
            this.stateApplied = true;
            await this.loadRequest(requestId);
            return;
        }
        await this.loadContext();
    }

    // ------------------------------------------------------------ Form context

    async loadContext() {
        this.mode = 'loading';
        try {
            this.context = await getFormContext();
            this.contactPhone = this.context.phone || '';
            this.applyQuickStart();
            this.mode = 'form';
        } catch (e) {
            if (e && e.body && e.body.message === NO_MEMBER) {
                this.mode = 'noMember';
                return;
            }
            this.loadError = this.messageOf(e, 'We could not load the roadside form. Please try again.');
            this.mode = 'error';
        }
    }

    /** Applies c__service, c__vehicle and c__location from the dashboard quick start. */
    applyQuickStart() {
        const state = this.pageState || {};
        if (state.c__service && SERVICES.some((s) => s.key === state.c__service)) {
            this.serviceType = state.c__service;
        }
        if (state.c__location) {
            this.locationText = state.c__location;
        }
        const vehicles = this.vehicles;
        if (state.c__vehicle) {
            const typed = state.c__vehicle.toLowerCase();
            const match = vehicles.find(
                (v) =>
                    (v.label && v.label.toLowerCase().includes(typed)) ||
                    (v.plate && typed.includes(v.plate.toLowerCase()))
            );
            this.vehicleChoice = match ? match.id : undefined;
        }
        if (!this.vehicleChoice) {
            this.vehicleChoice = vehicles.length ? vehicles[0].id : NEW_VEHICLE;
        }
        this.stateApplied = true;
    }

    // ------------------------------------------------------------ Getters

    get isLoading() {
        return this.mode === 'loading';
    }
    get isForm() {
        return this.mode === 'form';
    }
    get isConfirmation() {
        return this.mode === 'confirmation';
    }
    get isTracker() {
        return this.mode === 'tracker';
    }
    get isError() {
        return this.mode === 'error';
    }
    get isNoMember() {
        return this.mode === 'noMember';
    }

    get isActive() {
        return !!(this.context && this.context.isActive);
    }
    get isBlocked() {
        return !this.isActive;
    }
    get membershipStatusText() {
        return (this.context && this.context.membershipStatus) || 'not active';
    }
    get renewLink() {
        return (this.context && this.context.renewUrl) || this.renewUrl || DEFAULT_RENEW_URL;
    }
    get submitDisabled() {
        return this.isBlocked || this.submitting;
    }

    get services() {
        return SERVICES.map((s) => {
            const selected = s.key === this.serviceType;
            return {
                ...s,
                cls: selected ? 'tile tile-active' : 'tile',
                checked: selected ? 'true' : 'false',
                tabIndex: selected || (!this.serviceType && s.key === 'Tow') ? '0' : '-1'
            };
        });
    }
    get serviceGroupClass() {
        return this.serviceError ? 'tiles tiles-error' : 'tiles';
    }

    get vehicles() {
        return (this.context && this.context.vehicles) || [];
    }
    get vehicleOptions() {
        const options = this.vehicles.map((v) => ({ label: v.label, value: v.id }));
        options.push({ label: '+ Add a new vehicle', value: NEW_VEHICLE });
        return options;
    }
    get isNewVehicle() {
        return this.vehicleChoice === NEW_VEHICLE;
    }

    get callsRemaining() {
        return this.context ? this.context.callsRemaining : 0;
    }
    get callsAllowed() {
        return this.context ? this.context.callsAllowed : 4;
    }
    get noCallsLeft() {
        return !!(this.context && this.context.noCallsLeft);
    }
    get tier() {
        return (this.context && this.context.tier) || '';
    }
    get isTow() {
        return this.serviceType === 'Tow';
    }
    get isFuel() {
        return this.serviceType === 'Fuel Delivery';
    }
    get towText() {
        const miles = (this.context && this.context.towMiles) || 0;
        return `Your ${this.tier} membership covers towing up to ${miles} miles.`;
    }
    get fuelText() {
        return this.context && this.context.freeFuel
            ? `Fuel is included free with your ${this.tier} membership.`
            : 'Fuel will be charged at cost; delivery is covered.';
    }
    get fuelClass() {
        return this.context && this.context.freeFuel ? 'aaa-success note' : 'aaa-warning note';
    }
    get locateLabel() {
        return this.locating ? 'Finding you…' : 'Use my current location';
    }

    // tracker
    get trackerSteps() {
        const step = (this.request && this.request.statusStep) || 0;
        return STEPS.map((label, index) => {
            const n = index + 1;
            let cls = 'step';
            if (n < step) {
                cls += ' step-done';
            } else if (n === step) {
                cls += ' step-current';
            }
            return { label, key: label, cls, current: n === step ? 'step' : 'false' };
        });
    }
    get trackerStep() {
        return (this.request && this.request.statusStep) || 0;
    }
    get showTechnician() {
        const r = this.request;
        return !!(r && (r.status === 'Assigned' || r.status === 'En Route') && (r.technician || r.etaMinutes != null));
    }
    get hasEta() {
        return !!(this.request && this.request.etaMinutes != null);
    }
    get refreshLabel() {
        return this.refreshing ? 'Refreshing…' : 'Refresh';
    }

    // ------------------------------------------------------------ Handlers

    handleServiceSelect(event) {
        this.serviceType = event.currentTarget.dataset.key;
        this.serviceError = undefined;
    }

    handleServiceKey(event) {
        const keys = SERVICES.map((s) => s.key);
        const current = Math.max(0, keys.indexOf(this.serviceType));
        let next;
        if (event.key === 'ArrowRight' || event.key === 'ArrowDown') {
            next = (current + 1) % keys.length;
        } else if (event.key === 'ArrowLeft' || event.key === 'ArrowUp') {
            next = (current - 1 + keys.length) % keys.length;
        } else if (event.key === ' ' || event.key === 'Enter') {
            event.preventDefault();
            this.serviceType = event.currentTarget.dataset.key;
            this.serviceError = undefined;
            return;
        } else {
            return;
        }
        event.preventDefault();
        this.serviceType = keys[next];
        this.serviceError = undefined;
        const tiles = this.template.querySelectorAll('.tile');
        if (tiles[next]) {
            tiles[next].focus();
        }
    }

    handleVehicleChoice(event) {
        this.vehicleChoice = event.detail.value;
        this.vehicleError = undefined;
    }

    handleNewVehicleField(event) {
        const field = event.target.dataset.field;
        this.newVehicle = { ...this.newVehicle, [field]: event.target.value };
    }

    handleLocationText(event) {
        this.locationText = event.target.value;
    }

    handlePhone(event) {
        this.contactPhone = event.target.value;
    }

    handleUseLocation() {
        if (!navigator.geolocation) {
            this.locationNote = 'Location is not available on this device. Please type the address.';
            return;
        }
        this.locating = true;
        this.locationNote = undefined;
        navigator.geolocation.getCurrentPosition(
            (pos) => {
                this.locating = false;
                this.latitude = Number(pos.coords.latitude.toFixed(6));
                this.longitude = Number(pos.coords.longitude.toFixed(6));
                this.locationText = `Current location (${this.latitude}, ${this.longitude})`;
                this.locationNote = 'Location added. You can add a landmark to help us find you.';
            },
            () => {
                this.locating = false;
                this.latitude = undefined;
                this.longitude = undefined;
                this.locationNote = 'We could not get your location. Please type the address.';
            },
            { enableHighAccuracy: true, timeout: 15000, maximumAge: 60000 }
        );
    }

    async handleSubmit() {
        if (this.submitDisabled) {
            return;
        }
        this.formError = undefined;
        if (!this.validateClient()) {
            this.formError = 'Please fill in the highlighted details.';
            return;
        }
        this.submitting = true;
        try {
            const res = await submitRequest({ requestJson: JSON.stringify(this.buildRequest()) });
            this.handleResponse(res);
        } catch (e) {
            this.formError = this.messageOf(e, 'We could not send your request. Please try again.');
        } finally {
            this.submitting = false;
        }
    }

    handleResponse(res) {
        if (res && res.success) {
            const payload = JSON.parse(res.payload || '{}');
            this.confirmation = {
                caseId: payload.caseId,
                requestNumber: payload.requestNumber,
                status: payload.status || 'Submitted',
                chargesApply: payload.chargesApply,
                serviceType: this.serviceType,
                vehicle: this.selectedVehicleLabel()
            };
            this.mode = 'confirmation';
            return;
        }
        const code = res && res.code;
        if (code === 'NOT_ACTIVE') {
            this.context = { ...this.context, isActive: false };
        } else if (code === 'VALIDATION' && res.payload) {
            this.applyServerErrors(JSON.parse(res.payload));
        }
        this.formError = (res && res.message) || 'We could not send your request. Please try again.';
    }

    handleTrack() {
        if (this.confirmation && this.confirmation.caseId) {
            this.loadRequest(this.confirmation.caseId);
        }
    }

    handleHome() {
        this[NavigationMixin.Navigate]({ type: 'comm__namedPage', attributes: { name: 'Home' } });
    }

    handleNewRequest() {
        this.confirmation = undefined;
        this.request = undefined;
        this.loadContext();
    }

    async handleRefresh() {
        if (this.request && this.request.id) {
            this.refreshing = true;
            await this.loadRequest(this.request.id);
            this.refreshing = false;
        }
    }

    // ------------------------------------------------------------ Tracker

    async loadRequest(caseId) {
        if (!this.request) {
            this.mode = 'loading';
        }
        try {
            this.request = await getRequest({ caseId });
            this.mode = 'tracker';
        } catch (e) {
            this.loadError = this.messageOf(e, 'We could not load this request. Please try again.');
            this.mode = 'error';
        }
    }

    // ------------------------------------------------------------ Helpers

    validateClient() {
        let valid = true;
        if (!this.serviceType) {
            this.serviceError = 'Choose a service type.';
            valid = false;
        }
        if (!this.vehicleChoice) {
            this.vehicleError = 'Choose a saved vehicle or add a new one.';
            valid = false;
        }
        this.template.querySelectorAll('lightning-input, lightning-textarea, lightning-radio-group').forEach((el) => {
            if (typeof el.setCustomValidity === 'function' && el.dataset.server) {
                el.setCustomValidity('');
                delete el.dataset.server;
            }
            if (!el.reportValidity()) {
                valid = false;
            }
        });
        return valid;
    }

    buildRequest() {
        const req = {
            serviceType: this.serviceType,
            locationText: this.locationText,
            contactPhone: this.contactPhone,
            latitude: this.latitude,
            longitude: this.longitude
        };
        if (this.isNewVehicle) {
            req.newVehicle = { ...this.newVehicle };
        } else {
            req.vehicleId = this.vehicleChoice;
        }
        return req;
    }

    selectedVehicleLabel() {
        if (this.isNewVehicle) {
            const v = this.newVehicle;
            return [`${v.year} ${v.make} ${v.model}`.trim(), v.colour, (v.plate || '').toUpperCase()]
                .filter((p) => p)
                .join(' · ');
        }
        const match = this.vehicles.find((v) => v.id === this.vehicleChoice);
        return match ? match.label : '';
    }

    /** Maps the server VALIDATION field map back onto the matching inputs (AC14). */
    applyServerErrors(errors) {
        if (errors.serviceType) {
            this.serviceError = errors.serviceType;
        }
        if (errors.vehicle) {
            this.vehicleError = errors.vehicle;
        }
        const map = { location: 'location', contactPhone: 'contactPhone' };
        NEW_VEHICLE_FIELDS.forEach((f) => {
            map[f] = f;
        });
        Object.keys(errors).forEach((key) => {
            const name = map[key];
            if (!name) {
                return;
            }
            const el = this.template.querySelector(`[data-field="${name}"]`);
            if (el && typeof el.setCustomValidity === 'function') {
                el.setCustomValidity(errors[key]);
                el.dataset.server = 'true';
                el.reportValidity();
            }
        });
    }

    messageOf(error, fallback) {
        const body = error && error.body;
        if (body && body.message && body.message !== 'ACCESS_DENIED') {
            return body.message;
        }
        return fallback;
    }
}
