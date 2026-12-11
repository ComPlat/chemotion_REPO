/* eslint-disable react/forbid-prop-types */
import React from 'react';
import PropTypes from 'prop-types';
import { Modal } from 'react-bootstrap';
import { MolViewer } from 'react-molviewer';
import UIStore from 'src/stores/alt/stores/UIStore';
// PublicStore holds the moleculeViewer flag for anonymous Repository visitors
// (UIStore is only populated for authenticated ELN users).
import PublicStore from 'src/repo/stores/PublicStore';
import LoadingActions from 'src/stores/alt/actions/LoadingActions';
import MolViewerSet from 'src/components/viewer/MolViewerSet';

function MolViewerModal(props) {
  const {
    fileContent, handleModalOpen, isPublic, viewType, show
  } = props;
  const config = UIStore.getState().moleculeViewer || PublicStore.getState().moleculeViewer;

  if (!config?.featureEnabled || !fileContent) return null;

  // Molfile -> 3D conversion (chembox/RDKit). Anonymous Repository visitors use
  // the public route (PublicRepoAPI#represent_structure); logged-in ELN users
  // use the authenticated Labimotion converter route
  // (Labimotion::ConverterAPI), which performs the same chembox conversion.
  const src = isPublic
    ? '/api/v1/public/represent/structure'
    : '/api/v1/converter/structure';

  const handleHide = () => {
    // Ensure global loading spinner is stopped when the modal is closed,
    // even if the MolViewer unmounts before its callback fires.
    handleModalOpen();
    // Use setTimeout to defer outside any ongoing dispatch cycle
    setTimeout(() => {
      LoadingActions.stop();
    }, 0);
  };

  return (
    <Modal
      animation
      centered
      className="modal-xxxl"
      show={show}
      onHide={handleHide}
    >
      <Modal.Header closeButton>
        <Modal.Title>
          {MolViewerSet.INFO}
        </Modal.Title>
      </Modal.Header>
      <Modal.Body>
        <MolViewer
          molContent={fileContent}
          viewType={viewType}
          fnInit={() => LoadingActions.start()}
          fnCb={() => LoadingActions.stop()}
          src={src}
        />
      </Modal.Body>
    </Modal>
  );
}

MolViewerModal.propTypes = {
  fileContent: PropTypes.oneOfType([PropTypes.string, PropTypes.object])
    .isRequired,
  handleModalOpen: PropTypes.func.isRequired,
  isPublic: PropTypes.bool,
  show: PropTypes.bool.isRequired,
  viewType: PropTypes.string.isRequired,
};

MolViewerModal.defaultProps = { isPublic: false };

export default MolViewerModal;
