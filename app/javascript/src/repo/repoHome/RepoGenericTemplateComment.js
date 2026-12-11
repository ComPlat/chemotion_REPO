import React, { useState, useEffect, useCallback } from 'react';
import PropTypes from 'prop-types';
import { Modal, Button, ButtonToolbar, Form, Alert } from 'react-bootstrap';
import LabimotionTemplateCommentFetcher from 'src/fetchers/LabimotionTemplateCommentFetcher';
import NotificationActions from 'src/stores/alt/actions/NotificationActions';
import UserStore from 'src/stores/alt/stores/UserStore';
import RepoConst from 'src/repo/chemrepo/common/RepoConst';

// Template Hub "Leave a comment" button + modal. Only shown to logged-in users
// (not anonymous external reviewers, whose addresses are synthetic);
// the comment is mailed to the LabIMotion admin and the template owner.
const RepoGenericTemplateComment = ({ type, identifier, name, version }) => {
  const [currentUser, setCurrentUser] = useState(
    UserStore.getState()?.currentUser || null,
  );
  const [modalShow, setModalShow] = useState(false);
  const [comment, setComment] = useState('');
  const [sending, setSending] = useState(false);
  const [error, setError] = useState(null);

  const onUserChange = useCallback((state) => {
    if (state && 'currentUser' in state)
      setCurrentUser(state.currentUser || null);
  }, []);

  useEffect(() => {
    UserStore.listen(onUserChange);
    return () => UserStore.unlisten(onUserChange);
  }, [onUserChange]);

  const handleHide = () => {
    setModalShow(false);
    setError(null);
  };

  const sendComment = () => {
    setSending(true);
    setError(null);
    LabimotionTemplateCommentFetcher.send(type, identifier, comment, version)
      .then(() => {
        NotificationActions.add({
          title: 'Comment sent',
          message: 'Your comment has been sent.',
          level: 'success',
          position: 'tc',
        });
        setComment('');
        setModalShow(false);
      })
      .catch((e) => setError(e.message))
      .finally(() => setSending(false));
  };

  if (
    !currentUser?.id ||
    currentUser.type === RepoConst.U_TYPE.ANONYMOUS ||
    !identifier
  )
    return null;

  return (
    <>
      <Button
        size="sm"
        variant="outline-dark"
        title="Leave a comment about this template"
        onClick={() => setModalShow(true)}
      >
        <i className="fa fa-envelope-o" aria-hidden="true" />
      </Button>
      <Modal show={modalShow} onHide={handleHide} centered>
        <Modal.Header closeButton>
          <Modal.Title>
            {`Comments on template ${name}${version ? ` v${version}` : ''}`}
          </Modal.Title>
        </Modal.Header>
        <Modal.Body>
          <p className="text-muted">
            Your comment will be sent to the LabIMotion admin and the owner of
            this template, together with your name and email address so they can
            reply.
          </p>
          {error && <Alert variant="danger">{error}</Alert>}
          <Form.Control
            as="textarea"
            style={{ height: '300px' }}
            maxLength={5000}
            value={comment}
            onChange={(e) => setComment(e.target.value)}
          />
          <br />
          <ButtonToolbar className="gap-2">
            <Button variant="warning" onClick={handleHide}>
              Close
            </Button>
            <Button
              variant="primary"
              onClick={sendComment}
              disabled={sending || !comment.trim()}
            >
              {sending ? 'Sending…' : 'Send'}
            </Button>
          </ButtonToolbar>
        </Modal.Body>
      </Modal>
    </>
  );
};

RepoGenericTemplateComment.propTypes = {
  type: PropTypes.oneOf(['element', 'segment', 'dataset']).isRequired,
  identifier: PropTypes.string,
  name: PropTypes.string,
  version: PropTypes.string,
};

RepoGenericTemplateComment.defaultProps = {
  identifier: null,
  name: '',
  version: null,
};

export default RepoGenericTemplateComment;
