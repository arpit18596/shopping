import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import basePath from '@salesforce/community/basePath';

/** Roadside page address; the named-page reference does not resolve for this deployed page. */
const ROADSIDE_PATH = '/roadside-help';

const SERVICES = [
    { key: 'Tow', label: 'Tow', icon: 'utility:truck' },
    { key: 'Battery', label: 'Battery', icon: 'utility:power' },
    { key: 'Flat Tyre', label: 'Flat tyre', icon: 'utility:record' },
    { key: 'Lockout', label: 'Lockout', icon: 'utility:lock' },
    { key: 'Fuel Delivery', label: 'Fuel', icon: 'utility:fuel' }
];

export default class AaaRoadsideQuickStart extends NavigationMixin(LightningElement) {
    @api data;
    selected = 'Tow';
    vehicle = '';
    location = '';

    get services() {
        return SERVICES.map((s) => ({
            ...s,
            cls: s.key === this.selected ? 'tile tile-active' : 'tile',
            pressed: s.key === this.selected ? 'true' : 'false'
        }));
    }

    get tier() {
        return this.data && this.data.membership ? this.data.membership.tier : '';
    }

    get isActive() {
        return !!(this.data && this.data.membership && this.data.membership.isActive);
    }

    get coverageText() {
        const miles = (this.data && this.data.towMiles) || 0;
        return `Covered: tow up to ${miles} miles (${this.tier})`;
    }

    get callsText() {
        const fc = this.data && this.data.freeCalls;
        return fc ? `${fc.remaining} of ${fc.allowed} free service calls left this year` : '';
    }

    handleSelect(event) {
        this.selected = event.currentTarget.dataset.key;
    }

    handleVehicle(event) {
        this.vehicle = event.target.value;
    }

    handleLocation(event) {
        this.location = event.target.value;
    }

    handleGetHelp() {
        this.goRoadside({});
    }

    handleRequest() {
        this.goRoadside({ c__service: this.selected, c__vehicle: this.vehicle, c__location: this.location });
    }

    goRoadside(state) {
        const params = Object.keys(state || {})
            .filter((key) => state[key] !== undefined && state[key] !== null && state[key] !== '')
            .map((key) => `${encodeURIComponent(key)}=${encodeURIComponent(state[key])}`)
            .join('&');
        const url = basePath + ROADSIDE_PATH + (params ? `?${params}` : '');
        this[NavigationMixin.Navigate]({ type: 'standard__webPage', attributes: { url } });
    }
}