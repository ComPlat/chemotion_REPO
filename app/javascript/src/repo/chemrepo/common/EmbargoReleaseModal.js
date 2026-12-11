import React from 'react';
import PropTypes from 'prop-types';
import { Button, Modal } from 'react-bootstrap';

// The last step before an embargo bundle is released. The bundle's licence is
// the most restrictive licence of its submissions and is fixed once released.
// Confirming only schedules the release: EmbargoReleaseJob runs it at night.
const EmbargoReleaseModal = ({
  show, bundleLabel, license, onHide, onConfirm,
}) => (
  <Modal centered size="lg" show={show} onHide={onHide}>
    <Modal.Header closeButton>
      <Modal.Title>Release embargo bundle [{bundleLabel}]</Modal.Title>
    </Modal.Header>
    <Modal.Body>
      <p className="text-muted">
        Releasing publishes every submission in this bundle and registers the bundle DOI with the licence
        {' '}
        <strong>{license || 'No License'}</strong>
        , the most restrictive licence of its submissions. It cannot be changed once the bundle is released.
      </p>
      <p className="text-muted mb-0">
        Releases are run as a scheduled job at night.
        Confirming schedules the bundle for the next nightly release, which can be cancelled until it runs;
        you will get a notification once the bundle has been published.
      </p>
    </Modal.Body>
    <Modal.Footer className="d-flex justify-content-start">
      <Button variant="secondary" onClick={onHide}>Cancel</Button>
      <Button variant="create" onClick={onConfirm}>Release</Button>
    </Modal.Footer>
  </Modal>
);

EmbargoReleaseModal.propTypes = {
  show: PropTypes.bool.isRequired,
  bundleLabel: PropTypes.string,
  license: PropTypes.string,
  onHide: PropTypes.func.isRequired,
  onConfirm: PropTypes.func.isRequired,
};

EmbargoReleaseModal.defaultProps = {
  bundleLabel: '',
  license: null,
};

export default EmbargoReleaseModal;
