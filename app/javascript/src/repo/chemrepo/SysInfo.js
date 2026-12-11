import React, { useEffect, useRef, useState } from 'react';
import { Button } from 'react-bootstrap';
import ContactEmail from 'src/repo/chemrepo/core/ContactEmail';
import UserStore from 'src/stores/alt/stores/UserStore';
import UserActions from 'src/stores/alt/actions/UserActions';

const sessSysInfoClosed = 'infoBarClosed';

// UserStore seeds `currentUser` as null and only replaces it once
// `UserActions.fetchCurrentUser` answers — with a user object when signed in, or
// with `undefined` when the API replies 401 to an anonymous visitor. `null` is
// therefore the only value still meaning "the user fetch has not reported yet".
// The value, not the arrival of an event, is what marks it resolved: unrelated
// UserStore updates (user labels, omniauth providers) emit as well and must not
// be mistaken for the answer we are waiting on.
const hasUserReported = (currentUser) => currentUser !== null;

// Anonymous visitors have nowhere to persist a preference, so they always see
// the banner apart from a within-session dismissal. Signed-in users see it until
// they dismiss it for good, which lives in their profile.
const isBannerVisibleFor = (currentUser) => {
  if (currentUser) return !currentUser.profile?.data?.sys_info_dismissed;
  return sessionStorage.getItem(sessSysInfoClosed) !== 'true';
};

const infoLink = (href, text) => {
  return (
    <a
      href={href}
      target="_blank"
      rel="noreferrer"
    >
      {text}
    </a>
  );
};

function SysInfo({ onClose }) {
  // `null` until the user fetch reports: render nothing rather than flash the
  // banner at a signed-in user who already dismissed it for good.
  const [visible, setVisible] = useState(null);
  const [currentUser, setCurrentUser] = useState(null);
  const resolved = useRef(false);

  useEffect(() => {
    const onUserChange = (state) => {
      if (resolved.current || !hasUserReported(state.currentUser)) return;
      // Resolve once. Later store updates must not re-open a banner the user
      // has since closed.
      resolved.current = true;

      const user = state.currentUser || null;
      const show = isBannerVisibleFor(user);
      setCurrentUser(user);
      setVisible(show);
      // Home offsets its content by the banner's height, so it has to learn
      // about a banner that never opens or it leaves an empty 60px slot.
      if (!show && onClose) onClose();
    };

    // Navigation already issues fetchCurrentUser() for the page; only listen.
    UserStore.listen(onUserChange);
    return () => UserStore.unlisten(onUserChange);
  }, [onClose]);

  const hide = () => {
    setVisible(false);
    if (onClose) onClose();
  };

  // Session-only: the banner returns on the next visit.
  const handleClose = () => {
    sessionStorage.setItem(sessSysInfoClosed, 'true');
    hide();
  };

  // Permanent, per user. PUT /profiles deep-merges `data` but overwrites the
  // sibling columns with whatever the payload carries, so the current values are
  // resent — otherwise dismissing the banner would silently reset the user's
  // display preferences and their curation level.
  const handleDismissForever = () => {
    const profile = currentUser?.profile;
    UserActions.updateUserProfile({
      data: { sys_info_dismissed: true },
      show_external_name: profile?.show_external_name,
      show_sample_name: profile?.show_sample_name,
      show_sample_short_label: profile?.show_sample_short_label,
      curation: profile?.curation,
    });
    hide();
  };

  // `visible` is null until resolved, which renders nothing just like false.
  return (
    visible && (
      <div role="alert" className="alert alert-info mb-0">
        <div className="d-flex align-items-center w-100">
          <i className="fa fa-bullhorn me-3" aria-hidden="true">
            {' '}
            &#41;&#41;&#41;
          </i>
          <div className="d-flex flex-grow-1">
            <div className="flex-grow-1 fw-bold">
              <span>
                New to the Repository? Check the{' '}
                {infoLink(
                  'https://chemotion.net/docs/repo/settings_preparation',
                  'Settings and Preparation',
                )}{' '}
                guide.{' '}
              </span>
              <span>
                Starting your research? Review our{' '}
                {infoLink(
                  'https://www.chemotion.net/docs/repo/workflow/new',
                  'How to provide data',
                )}{' '}
                instructions.{' '}
              </span>
              <span>
                Learn more in{' '}
                {infoLink('https://www.chemotion.net/docs/repo', 'How-To')}{' '}
                section, and feel free to reach out via{' '}
                <ContactEmail label="" size="xsm" />
                {' or '}
                <Button
                  variant='outline-primary'
                  size="xsm"
                  onClick={() =>
                    window.open(
                      'https://github.com/ComPlat/chemotion_REPO',
                      '_blank',
                    )
                  }
                >
                  <img
                    src="/images/repo/mark-github.svg"
                    className="pubchem-logo"
                    alt="Chemotion Repository at GitHub"
                    title="Chemotion Repository at GitHub"
                  />
                </Button>
              </span>
            </div>
            <div className="d-flex justify-content-end">
              {currentUser && (
                <Button
                  size="xsm"
                  variant="info"
                  className="me-2 text-nowrap"
                  onClick={handleDismissForever}
                >
                  Don&apos;t show again
                </Button>
              )}
              <Button size="xsm" variant="info" onClick={handleClose}>
                Close
              </Button>
            </div>
          </div>
        </div>
      </div>
    )
  );
}

export default SysInfo;
