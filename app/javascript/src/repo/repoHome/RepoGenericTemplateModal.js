import React, { useState, useCallback } from 'react';
import PropTypes from 'prop-types';
import { Modal, Button, ButtonToolbar } from 'react-bootstrap';
import { GenInterface } from 'chem-generic-ui';
import { cloneDeep } from 'lodash';

// Reusable styles
const styles = {
  triggerButton: {
    marginLeft: '5px',
  },
  modalBody: {
    maxHeight: '70vh',
    overflowY: 'auto',
    overflowX: 'hidden',
  },
};

// Constants for reusability
const MODAL_CONFIG = {
  dialogClassName: 'news-preview-dialog',
  titleTemplate: name => (name ? `Template Example for ${name}` : 'Template Example'),
  buttonTitle: 'View Template Example',
};

// GenInterface edits `generic` in place and hands it back through fnChange, so
// the example works on its own copy: the grid row's properties_release is what
// the Download button exports, and the example's input must not reach it.
const exampleOf = element => {
  const release = element.properties_release || {};
  return {
    ...cloneDeep(element),
    properties_release: cloneDeep(release),
    properties: cloneDeep(release),
  };
};

const RepoGenericTemplateModal = ({ element, name }) => {
  const [modalShow, setModalShow] = useState(false);
  const [example, setExample] = useState(null);

  // Every open starts from the row as released.
  const handleModalShow = useCallback(() => {
    setExample(exampleOf(element));
    setModalShow(true);
  }, [element]);
  const handleModalHide = useCallback(() => setModalShow(false), []);

  // The form re-renders only when a new object lands in state.
  const handleExampleChange = useCallback(updated => {
    setExample({ ...updated });
  }, []);

  return (
    <>
      <Button
        onClick={handleModalShow}
        style={styles.triggerButton}
        title={MODAL_CONFIG.buttonTitle}
        size="sm"
      >
        <i className="fa fa-eye" />
        &nbsp;View Example
      </Button>

      <Modal
        show={modalShow}
        onHide={handleModalHide}
        size="xl"
      >
        <Modal.Header closeButton>
          <Modal.Title>{MODAL_CONFIG.titleTemplate(name)}</Modal.Title>
        </Modal.Header>

        <Modal.Body style={styles.modalBody}>
          {example ? (
            <GenInterface
              generic={example}
              fnChange={handleExampleChange}
              isPreview={false}
              isActiveWF={false}
              fnNavi={() => {}}
            />
          ) : null}
        </Modal.Body>

        <Modal.Footer>
          <ButtonToolbar>
            <Button variant="warning" onClick={handleModalHide}>
              Close
            </Button>
          </ButtonToolbar>
        </Modal.Footer>
      </Modal>
    </>
  );
};

RepoGenericTemplateModal.propTypes = {
  element: PropTypes.shape({
    id: PropTypes.number,
    elementType: PropTypes.string,
    properties_release: PropTypes.shape({}),
  }).isRequired,
  name: PropTypes.string.isRequired,
};

export default RepoGenericTemplateModal;
