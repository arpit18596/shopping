import { LightningElement, api } from 'lwc';
import { NavigationMixin } from 'lightning/navigation';
import isGuest from '@salesforce/user/isGuest';
import USER_ID from '@salesforce/user/Id';
import getDashboard from '@salesforce/apex/AAA_MemberDashboardController.getDashboard';

const NAV = [
    { key: 'home', label: 'Home', page: 'Home' },
    { key: 'card', label: 'My Card', page: 'My_Card__c' },
    { key: 'roadside', label: 'Get Roadside Help', page: 'Roadside_Help__c' },
    { key: 'insurance', label: 'Insurance', page: 'Insurance_Quote__c' },
    { key: 'discounts', label: 'Discounts', page: 'Discounts__c' },
    { key: 'travel', label: 'Travel', page: 'Travel__c' }
];

export default class AaaSiteHeader extends NavigationMixin(LightningElement) {
    @api title = 'Member Portal';
    @api subtitle = 'AAA Member Experience Portal';
    @api activeItem = 'home';
    @api firstName;
    @api tierLabel;
    @api initials;

    isGuest = isGuest;
    userId = USER_ID;
    loadedMember;

    connectedCallback() {
        if (!this.isGuest && !this.firstName) {
            this.loadMember();
        }
    }

    /** Pages that place the header on its own pass no member details, so load them here. */
    async loadMember() {
        try {
            const dashboard = await getDashboard();
            this.loadedMember = {
                firstName: dashboard.firstName,
                initials: dashboard.initials,
                tier: dashboard.membership ? dashboard.membership.tier : null
            };
        } catch (e) {
            this.loadedMember = undefined;
        }
    }

    get navItems() {
        return NAV.map((item) => ({
            ...item,
            cssClass: item.key === this.activeItem ? 'nav-link nav-link-active' : 'nav-link',
            ariaCurrent: item.key === this.activeItem ? 'page' : 'false'
        }));
    }

    get greeting() {
        const name = this.firstName || (this.loadedMember && this.loadedMember.firstName);
        return name ? `Hi, ${name}` : 'Hi there';
    }

    get tierText() {
        const tier = this.tierLabel || (this.loadedMember && this.loadedMember.tier);
        return tier ? `${tier} member` : 'AAA member';
    }

    get avatarText() {
        return this.initials || (this.loadedMember && this.loadedMember.initials) || 'AAA';
    }

    handleNav(event) {
        event.preventDefault();
        const page = event.currentTarget.dataset.page;
        this.navigate(page);
    }

    handleSignIn() {
        this.navigate('Login');
    }

    handleRegister() {
        this.navigate('Register');
    }

    navigate(name) {
        this[NavigationMixin.Navigate]({ type: 'comm__namedPage', attributes: { name } });
    }
}