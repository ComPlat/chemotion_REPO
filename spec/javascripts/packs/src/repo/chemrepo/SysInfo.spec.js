import React from 'react';
import { Button } from 'react-bootstrap';
import { configure, mount } from 'enzyme';
import {
  describe, it, beforeEach, afterEach
} from 'mocha';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import expect from 'expect';
import sinon from 'sinon';
import SysInfo from 'src/repo/chemrepo/SysInfo';
import UserStore from 'src/stores/alt/stores/UserStore';
import UserActions from 'src/stores/alt/actions/UserActions';

configure({ adapter: new Adapter() });

const signedIn = (dismissed) => ({
  id: 1,
  profile: { data: dismissed ? { sys_info_dismissed: true } : {} },
});

describe('SysInfo', () => {
  let emitUserState;
  let onClose;
  let updateUserProfile;

  beforeEach(() => {
    // SysInfo only listens; capture the subscriber so each test can play the
    // role of the fetchCurrentUser answer landing in UserStore.
    sinon.stub(UserStore, 'listen').callsFake((cb) => { emitUserState = cb; });
    sinon.stub(UserStore, 'unlisten');
    updateUserProfile = sinon.stub(UserActions, 'updateUserProfile');
    onClose = sinon.spy();
    sessionStorage.clear();
  });

  afterEach(() => {
    sinon.restore();
    emitUserState = undefined;
  });

  const render = () => mount(React.createElement(SysInfo, { onClose }));
  const isBannerShown = (wrapper) => wrapper.update().find('div[role="alert"]').exists();
  const findButton = (wrapper, label) =>
    wrapper.update().find(Button).filterWhere((b) => b.text().includes(label));

  describe('visibility matrix', () => {
    it('stays hidden before UserStore emits at all', () => {
      const wrapper = render();
      expect(isBannerShown(wrapper)).toBe(false);
      expect(onClose.called).toBe(false);
    });

    it('stays undecided when an unrelated store update lands first', () => {
      const wrapper = render();
      // Navigation also fetches labels and omniauth providers; those emit while
      // currentUser is still the store's initial null. Treating that as
      // "anonymous" would flash the banner at a user who dismissed it for good.
      emitUserState({ currentUser: null, labels: ['a'] });
      expect(isBannerShown(wrapper)).toBe(false);
      expect(onClose.called).toBe(false);

      // ...and the real answer still decides.
      emitUserState({ currentUser: signedIn(true) });
      expect(isBannerShown(wrapper)).toBe(false);
      expect(onClose.calledOnce).toBe(true);
    });

    it('still decides once the user fetch reports after an unrelated update', () => {
      const wrapper = render();
      emitUserState({ currentUser: null, labels: ['a'] });
      emitUserState({ currentUser: signedIn(false) });
      expect(isBannerShown(wrapper)).toBe(true);
    });

    it('shows the banner for an anonymous visitor', () => {
      const wrapper = render();
      // The API answers 401 for an anonymous visitor, so UserStore reports undefined.
      emitUserState({ currentUser: undefined });
      expect(isBannerShown(wrapper)).toBe(true);
    });

    it('shows the banner for a signed-in user who has not dismissed it', () => {
      const wrapper = render();
      emitUserState({ currentUser: signedIn(false) });
      expect(isBannerShown(wrapper)).toBe(true);
    });

    it('hides the banner for a signed-in user who dismissed it for good', () => {
      const wrapper = render();
      emitUserState({ currentUser: signedIn(true) });
      expect(isBannerShown(wrapper)).toBe(false);
    });

    it('tells Home to close the layout gap when it never opens', () => {
      const wrapper = render();
      emitUserState({ currentUser: signedIn(true) });
      wrapper.update();
      expect(onClose.calledOnce).toBe(true);
    });

    it('honours a within-session dismissal for an anonymous visitor', () => {
      sessionStorage.setItem('infoBarClosed', 'true');
      const wrapper = render();
      emitUserState({ currentUser: undefined });
      expect(isBannerShown(wrapper)).toBe(false);
    });

    it('ignores a stale session dismissal for a signed-in user', () => {
      sessionStorage.setItem('infoBarClosed', 'true');
      const wrapper = render();
      emitUserState({ currentUser: signedIn(false) });
      expect(isBannerShown(wrapper)).toBe(true);
    });

    it('does not re-open a closed banner on a later store update', () => {
      const wrapper = render();
      emitUserState({ currentUser: signedIn(false) });
      findButton(wrapper, 'Close').simulate('click');
      expect(isBannerShown(wrapper)).toBe(false);

      // An unrelated UserStore update (labels, omniauth providers) emits too.
      emitUserState({ currentUser: signedIn(false) });
      expect(isBannerShown(wrapper)).toBe(false);
    });
  });

  describe('dismissal', () => {
    it('offers "Don\'t show again" only to signed-in users', () => {
      const wrapper = render();
      emitUserState({ currentUser: undefined });
      expect(findButton(wrapper, "Don't show again").exists()).toBe(false);
      expect(findButton(wrapper, 'Close').exists()).toBe(true);
    });

    it('offers both buttons to a signed-in user', () => {
      const wrapper = render();
      emitUserState({ currentUser: signedIn(false) });
      expect(findButton(wrapper, "Don't show again").exists()).toBe(true);
      expect(findButton(wrapper, 'Close').exists()).toBe(true);
    });

    it('persists the flag to the profile on "Don\'t show again"', () => {
      const wrapper = render();
      emitUserState({ currentUser: signedIn(false) });
      findButton(wrapper, "Don't show again").simulate('click');

      expect(updateUserProfile.calledOnce).toBe(true);
      expect(updateUserProfile.firstCall.args[0].data).toEqual({ sys_info_dismissed: true });
      expect(isBannerShown(wrapper)).toBe(false);
      expect(onClose.called).toBe(true);
    });

    it('resends the sibling profile settings, which the API overwrites', () => {
      const wrapper = render();
      emitUserState({
        currentUser: {
          id: 1,
          profile: {
            data: {},
            show_external_name: true,
            show_sample_name: true,
            show_sample_short_label: false,
            curation: 5,
          },
        },
      });
      findButton(wrapper, "Don't show again").simulate('click');

      expect(updateUserProfile.firstCall.args[0]).toEqual({
        data: { sys_info_dismissed: true },
        show_external_name: true,
        show_sample_name: true,
        show_sample_short_label: false,
        curation: 5,
      });
    });

    it('keeps "Close" session-only and does not touch the profile', () => {
      const wrapper = render();
      emitUserState({ currentUser: signedIn(false) });
      findButton(wrapper, 'Close').simulate('click');

      expect(updateUserProfile.called).toBe(false);
      expect(sessionStorage.getItem('infoBarClosed')).toBe('true');
      expect(isBannerShown(wrapper)).toBe(false);
    });

    it('unsubscribes from UserStore on unmount', () => {
      const wrapper = render();
      wrapper.unmount();
      expect(UserStore.unlisten.calledOnce).toBe(true);
    });
  });
});
