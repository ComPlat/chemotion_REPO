import React, { useState } from 'react';
import PropTypes from 'prop-types';
import {
  Button, Col, Form, FormControl, FormGroup, Row, Table,
} from 'react-bootstrap';

// Accepts a bare DOI, a doi: prefix or a resolver URL, and keeps the bare
// "10.x/y" form — the same reduction the backend normalizer applies. Null for
// anything that is not a DOI.
export const sanitizeDoi = (value) => {
  const match = `${value || ''}`.trim().match(/(10\.\d{4,9}\/\S+)$/);
  return match ? match[1] : null;
};

const doiUrl = (doi) => `https://dx.doi.org/${doi}`;

// The works a template cites, each identified by its DOI. Published as DataCite
// relatedIdentifiers of relationType "References", which carry the DOI alone —
// the title is kept for the repository's own display.
const TemplateReferencesEditor = ({ references, onChange, disabled }) => {
  const [doi, setDoi] = useState('');
  const [title, setTitle] = useState('');

  const sanitized = sanitizeDoi(doi);
  const duplicate = !!sanitized && references.some((r) => r.doi === sanitized);
  const canAdd = !!sanitized && !duplicate && !disabled;

  const add = () => {
    if (!canAdd) return;
    onChange([...references, { doi: sanitized, title: title.trim() }]);
    setDoi('');
    setTitle('');
  };

  const remove = (index) => onChange(references.filter((_, i) => i !== index));

  // Enter in either field adds the reference rather than submitting the modal.
  const onKeyDown = (event) => {
    if (event.key !== 'Enter') return;
    event.preventDefault();
    add();
  };

  return (
    <FormGroup>
      <Row className="g-2 mb-2">
        <Col md={5}>
          <FormControl
            type="text"
            aria-label="Reference DOI"
            placeholder="DOI: 10.… or https://dx.doi.org/10.…"
            value={doi}
            disabled={disabled}
            isInvalid={doi.trim() !== '' && (!sanitized || duplicate)}
            onChange={(e) => setDoi(e.target.value)}
            onKeyDown={onKeyDown}
          />
        </Col>
        <Col md={5}>
          <FormControl
            type="text"
            aria-label="Reference title"
            placeholder="Title (optional)"
            value={title}
            disabled={disabled}
            onChange={(e) => setTitle(e.target.value)}
            onKeyDown={onKeyDown}
          />
        </Col>
        <Col md={2}>
          <Button size="sm" disabled={!canAdd} onClick={add}>
            <i className="fa fa-plus" />
            &nbsp;Add
          </Button>
        </Col>
      </Row>
      {references.length ? (
        <Table size="sm" striped bordered>
          <thead>
            <tr>
              <th>DOI</th>
              <th>Title</th>
              <th aria-label="actions" />
            </tr>
          </thead>
          <tbody>
            {references.map((reference, idx) => (
              <tr key={reference.doi}>
                <td>
                  <a href={doiUrl(reference.doi)} target="_blank" rel="noopener noreferrer">
                    <code>{reference.doi}</code>
                  </a>
                </td>
                <td>{reference.title || ''}</td>
                <td>
                  <Button size="sm" variant="danger" disabled={disabled} onClick={() => remove(idx)}>
                    <i className="fa fa-trash-o" />
                  </Button>
                </td>
              </tr>
            ))}
          </tbody>
        </Table>
      ) : null}
      <Form.Text className={duplicate ? 'text-danger' : 'text-muted'}>
        {duplicate
          ? 'That DOI is already on the list.'
          : 'Optional. Each DOI is published as a DataCite “References” related identifier.'}
      </Form.Text>
    </FormGroup>
  );
};

TemplateReferencesEditor.propTypes = {
  references: PropTypes.arrayOf(PropTypes.object).isRequired,
  onChange: PropTypes.func.isRequired,
  disabled: PropTypes.bool,
};

TemplateReferencesEditor.defaultProps = {
  disabled: false,
};

export default TemplateReferencesEditor;
