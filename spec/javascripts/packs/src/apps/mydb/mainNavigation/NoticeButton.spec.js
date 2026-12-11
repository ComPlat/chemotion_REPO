import React from 'react';
import { configure, mount } from 'enzyme';
import Adapter from '@wojtekmaj/enzyme-adapter-react-17';
import expect from 'expect';
import sinon from 'sinon';
import {
  describe, it, beforeEach, afterEach
} from 'mocha';
import NoticeButton from 'src/apps/mydb/mainNavigation/topbar/NoticeButton';
import NotificationButton from 'src/apps/mydb/mainNavigation/topbar/NotificationButton';
import MessagesFetcher from 'src/fetchers/MessagesFetcher';
import NotificationActions from 'src/stores/alt/actions/NotificationActions';
import UserStore from 'src/stores/alt/stores/UserStore';
import { StoreContext } from 'src/stores/mobx/RootStore';

configure({ adapter: new Adapter() });

const flush = () => new Promise((resolve) => { setTimeout(resolve, 0); });

const message = (id, subject) => ({
  id,
  subject,
  sender_name: 'System Administrator',
  created_at: '2026-11-10T09:00:00Z',
  content: { data: `message ${id}` },
});

const REPORT = 'Report Generator Notification';
const OLD_REPORT = message(1, REPORT);
const OLD_OTHER = message(2, 'Shared Collection With Me');
const NEW_REPORT = message(3, REPORT);
const NEW_OTHER = message(4, 'Shared Collection With Me');

describe('NoticeButton pop-ups', () => {
  let popups;
  let fetches;
  let script;
  let wrapper;

  const render = async (popupSetting) => {
    sinon.stub(UserStore, 'getState').returns({
      currentUser: { id: 1, profile: { data: { notification_popup: popupSetting } } },
    });
    wrapper = mount(
      <StoreContext.Provider value={{ attachmentNotificationStore: { addMessage() {} } }}>
        <NoticeButton />
      </StoreContext.Provider>
    );
    await flush();
  };

  // The bell asks the server again: the second fetch of a page that is open.
  const fetchAgain = async () => {
    wrapper.find(NotificationButton).prop('onClick')();
    await flush();
  };

  const poppedIds = () => popups.args.map(([notification]) => notification.uid);

  beforeEach(() => {
    // NoticeButton reads its own version from the application script tag.
    script = document.createElement('script');
    script.src = 'http://localhost/packs/js/application-abc123.js';
    document.head.appendChild(script);

    fetches = [
      { messages: [OLD_REPORT, OLD_OTHER], version: '' },
      { messages: [OLD_REPORT, OLD_OTHER, NEW_REPORT, NEW_OTHER], version: '' },
    ];
    sinon.stub(MessagesFetcher, 'configuration')
      .resolves({ messageEnable: 'false', messageAutoInterval: 6000, idleTimeout: 12 });
    sinon.stub(MessagesFetcher, 'fetchMessages').callsFake(() => Promise.resolve(fetches.shift()));
    popups = sinon.stub(NotificationActions, 'add');
  });

  afterEach(() => {
    wrapper.unmount();
    script.remove();
    sinon.restore();
  });

  it('pops up a report that finishes while the page is open, with pop-ups off', async () => {
    await render(false);
    await fetchAgain();

    expect(poppedIds()).toEqual([3]);
  });

  // Unread messages from before the page loaded would otherwise pop up again on
  // every reload until acknowledged.
  it('does not pop up reports that were unread when the page loaded', async () => {
    await render(false);

    expect(poppedIds()).toEqual([]);
  });

  // MessagesFetcher answers a failed request with an empty list; taking that as
  // "nothing unread" made the next fetch look like new arrivals.
  it('does not pop up old reports after a failed fetch', async () => {
    fetches = [
      { messages: [], version: '', failed: true },
      { messages: [OLD_REPORT, OLD_OTHER], version: '' },
      { messages: [], version: '', failed: true },
      { messages: [OLD_REPORT, OLD_OTHER, NEW_REPORT], version: '' },
    ];
    await render(false);
    await fetchAgain();
    await fetchAgain();
    await fetchAgain();

    expect(poppedIds()).toEqual([3]);
  });

  // The list holds the newest 100 unread; acknowledging some brings older ones in.
  it('does not pop up an older report that comes into the list later', async () => {
    fetches = [
      { messages: [OLD_OTHER, NEW_OTHER], version: '' },
      { messages: [OLD_REPORT, NEW_OTHER], version: '' },
    ];
    await render(false);
    await fetchAgain();

    expect(poppedIds()).toEqual([]);
  });

  it('pops up a report found by the regular poll', async () => {
    const clock = sinon.useFakeTimers({ toFake: ['setInterval', 'clearInterval'] });
    MessagesFetcher.configuration.resolves({ messageEnable: 'true', messageAutoInterval: 6000, idleTimeout: 12 });
    await render(false);
    clock.tick(6000);
    await flush();
    clock.tick(6000);
    await flush();

    expect(poppedIds()).toEqual([3]);
  });

  it('pops up everything with pop-ups on', async () => {
    await render(true);
    await fetchAgain();

    expect(poppedIds().sort()).toEqual([1, 2, 3, 4]);
  });
});
