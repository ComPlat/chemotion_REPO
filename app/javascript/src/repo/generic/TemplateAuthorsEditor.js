import React, { useEffect, useMemo, useState } from 'react';
import PropTypes from 'prop-types';
import { Button, FormGroup, Table } from 'react-bootstrap';
import Select from 'react-select';
import { AffiliationCell, OrcidCell, ReorderButtons } from 'src/repo/generic/TemplatePeople';
import { moveItem, recordToPerson, samePerson } from 'src/repo/generic/templatePersons';

// Authors editor for a template DOI's publication metadata — the DataCite
// creators. Contributors are edited separately (see TemplateContributorsEditor)
// because they need not be among the authors. The host injects
// `fetchCollaborations` (a function resolving to { authors: [...] }) so this
// component stays free of any host-app fetcher.
const TemplateAuthorsEditor = ({
  authors, onChange, disabled, currentUser, fetchCollaborations,
}) => {
  const [collaborations, setCollaborations] = useState([]);

  useEffect(() => {
    if (typeof fetchCollaborations !== 'function') return undefined;
    let active = true;
    fetchCollaborations()
      .then((result) => { if (active) setCollaborations((result && result.authors) || []); })
      .catch(() => {});
    return () => { active = false; };
    // Loaded once on mount; the host is expected to pass a stable function.
    // eslint-disable-next-line react-hooks/exhaustive-deps
  }, []);

  const remove = (index) => onChange(authors.filter((_, i) => i !== index));
  const move = (from, to) => onChange(moveItem(authors, from, to));

  const appendAuthor = (author) => {
    if (authors.some((a) => samePerson(a, author))) return;
    onChange([...authors, author]);
  };

  const hasCurrentUser = !!(currentUser && currentUser.id);

  const addMe = () => {
    if (!hasCurrentUser) return;
    appendAuthor(recordToPerson(currentUser));
  };

  const collaboratorOptions = useMemo(
    () => collaborations.map((c) => ({ value: c.id, label: c.name, user: c })),
    [collaborations],
  );

  const onSelectCollaborator = (option) => {
    if (option && option.user) appendAuthor(recordToPerson(option.user));
  };

  const meAlreadyAuthor = hasCurrentUser
    && authors.some((a) => samePerson(a, recordToPerson(currentUser)));

  return (
    <FormGroup>
      <div className="d-flex align-items-center gap-2 mb-2">
        <Button size="sm" disabled={disabled || !hasCurrentUser || meAlreadyAuthor} onClick={addMe}>
          Add me
        </Button>
        <div style={{ minWidth: '18rem' }}>
          <Select
            isDisabled={disabled}
            isSearchable
            placeholder="Add from my collaborators…"
            value={null}
            options={collaboratorOptions}
            onChange={onSelectCollaborator}
            menuPortalTarget={typeof document !== 'undefined' ? document.body : undefined}
            styles={{ menuPortal: (base) => ({ ...base, zIndex: 9999 }) }}
          />
        </div>
      </div>
      <Table size="sm" striped bordered>
        <thead>
          <tr>
            <th>Given name</th>
            <th>Family name</th>
            <th>ORCID</th>
            <th>Affiliation</th>
            <th aria-label="actions" />
          </tr>
        </thead>
        <tbody>
          {authors.length === 0 ? (
            <tr>
              <td colSpan={5} className="text-muted text-center">
                No authors yet — use “Add me” or “Add from my collaborators”.
              </td>
            </tr>
          ) : null}
          {authors.map((author, idx) => (
            // eslint-disable-next-line react/no-array-index-key
            <tr key={`author-${idx}`}>
              <td>{author.givenName || ''}</td>
              <td>{author.familyName || ''}</td>
              <td><OrcidCell orcid={author.orcid} /></td>
              <td><AffiliationCell affiliation={author.affiliation} rorId={author.ror_id} /></td>
              <td className="text-nowrap">
                <ReorderButtons
                  index={idx}
                  count={authors.length}
                  label="author"
                  disabled={disabled}
                  onMove={move}
                />
                <Button
                  size="sm"
                  variant="danger"
                  className="ms-2"
                  disabled={disabled}
                  title="Remove this author"
                  onClick={() => remove(idx)}
                >
                  <i className="fa fa-trash-o" />
                </Button>
              </td>
            </tr>
          ))}
        </tbody>
      </Table>
    </FormGroup>
  );
};

TemplateAuthorsEditor.propTypes = {
  authors: PropTypes.arrayOf(PropTypes.object).isRequired,
  onChange: PropTypes.func.isRequired,
  disabled: PropTypes.bool,
  // eslint-disable-next-line react/forbid-prop-types
  currentUser: PropTypes.object,
  // Returns a promise resolving to { authors: [...] } of collaborator records.
  fetchCollaborations: PropTypes.func,
};

TemplateAuthorsEditor.defaultProps = {
  disabled: false,
  currentUser: null,
  fetchCollaborations: null,
};

export default TemplateAuthorsEditor;
