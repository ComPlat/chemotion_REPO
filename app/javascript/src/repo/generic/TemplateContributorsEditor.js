import React, { useEffect, useMemo, useState } from 'react';
import PropTypes from 'prop-types';
import {
  Button, Form, FormGroup, Table,
} from 'react-bootstrap';
import Select from 'react-select';
import { AffiliationCell, OrcidCell, ReorderButtons } from 'src/repo/generic/TemplatePeople';
import {
  hasName, moveItem, personName, recordToPerson, samePerson,
} from 'src/repo/generic/templatePersons';

// The DataCite kernel-4 contributorType vocabulary, mirroring
// Labimotion::TemplateDoiHelpers::CONTRIBUTOR_TYPES. The list is closed —
// DataCite rejects anything else — so the role is picked, never typed.
export const CONTRIBUTOR_TYPES = [
  'ContactPerson', 'DataCollector', 'DataCurator', 'DataManager', 'Distributor',
  'Editor', 'HostingInstitution', 'Producer', 'ProjectLeader', 'ProjectManager',
  'ProjectMember', 'RegistrationAgency', 'RegistrationAuthority', 'RelatedPerson',
  'Researcher', 'ResearchGroup', 'RightsHolder', 'Sponsor', 'Supervisor',
  'WorkPackageLeader', 'Other',
];

export const DEFAULT_CONTRIBUTOR_TYPE = 'Researcher';

// The DataCite contributors of a template DOI — any number of them, including
// none. The same table as the authors, since a contributor is the same kind of
// person, with one column the authors do not have: the DataCite role, which is
// the only thing editable here. Everyone is picked from a record — the current
// user, an author, or a collaborator — so their names and identifiers come from
// that record rather than being retyped. Held apart from the authors all the
// same: a contributor need not be one of them. The host injects
// `fetchCollaborations` (a function resolving to { authors: [...] }) so this
// component stays free of any host-app fetcher.
const TemplateContributorsEditor = ({
  contributors, authors, onChange, disabled, currentUser, fetchCollaborations,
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

  const hasCurrentUser = !!(currentUser && currentUser.id);

  const remove = (index) => onChange(contributors.filter((_, i) => i !== index));
  const move = (from, to) => onChange(moveItem(contributors, from, to));
  const setRole = (index, role) => onChange(
    contributors.map((c, i) => (i === index ? { ...c, contributorType: role } : c)),
  );

  const append = (person) => {
    if (contributors.some((c) => samePerson(c, person))) return;
    onChange([...contributors, { contributorType: DEFAULT_CONTRIBUTOR_TYPE, ...person }]);
  };

  const addMe = () => {
    if (!hasCurrentUser) return;
    append(recordToPerson(currentUser));
  };

  const meAlreadyContributor = hasCurrentUser
    && contributors.some((c) => samePerson(c, recordToPerson(currentUser)));

  // Shortcuts, grouped so it is clear where each candidate comes from.
  const options = useMemo(() => {
    const groups = [];
    if (authors.length) {
      groups.push({
        label: 'Authors',
        options: authors
          .filter(hasName)
          .map((a, i) => ({ value: `author-${i}`, label: personName(a), person: a })),
      });
    }
    if (collaborations.length) {
      groups.push({
        label: 'My collaborators',
        options: collaborations.map((c) => ({ value: `collab-${c.id}`, label: c.name, person: recordToPerson(c) })),
      });
    }
    return groups;
  }, [authors, collaborations]);

  return (
    <FormGroup>
      <div className="d-flex align-items-center gap-2 mb-2">
        <Button size="sm" disabled={disabled || !hasCurrentUser || meAlreadyContributor} onClick={addMe}>
          Add me
        </Button>
        <div style={{ minWidth: '18rem' }}>
          <Select
            isDisabled={disabled}
            isSearchable
            placeholder="Add an author or a collaborator…"
            value={null}
            options={options}
            onChange={(option) => option && option.person && append(option.person)}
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
            <th>Role</th>
            <th aria-label="actions" />
          </tr>
        </thead>
        <tbody>
          {contributors.length === 0 ? (
            <tr>
              <td colSpan={6} className="text-muted text-center">
                No contributors — optional, and they need not be among the authors.
              </td>
            </tr>
          ) : null}
          {contributors.map((contributor, idx) => (
            // eslint-disable-next-line react/no-array-index-key
            <tr key={`contributor-${idx}`}>
              <td>{contributor.givenName || ''}</td>
              <td>{contributor.familyName || ''}</td>
              <td><OrcidCell orcid={contributor.orcid} /></td>
              <td><AffiliationCell affiliation={contributor.affiliation} rorId={contributor.ror_id} /></td>
              <td>
                <Form.Select
                  size="sm"
                  aria-label={`Role ${idx + 1}`}
                  value={contributor.contributorType || DEFAULT_CONTRIBUTOR_TYPE}
                  disabled={disabled}
                  onChange={(e) => setRole(idx, e.target.value)}
                >
                  {CONTRIBUTOR_TYPES.map((type) => (
                    <option key={type} value={type}>{type}</option>
                  ))}
                </Form.Select>
              </td>
              <td className="text-nowrap">
                <ReorderButtons
                  index={idx}
                  count={contributors.length}
                  label="contributor"
                  disabled={disabled}
                  onMove={move}
                />
                <Button
                  size="sm"
                  variant="danger"
                  className="ms-2"
                  disabled={disabled}
                  title="Remove this contributor"
                  onClick={() => remove(idx)}
                >
                  <i className="fa fa-trash-o" />
                </Button>
              </td>
            </tr>
          ))}
        </tbody>
      </Table>
      <Form.Text className="text-muted">
        Contributors are published as DataCite contributors, each in the role picked here.
      </Form.Text>
    </FormGroup>
  );
};

TemplateContributorsEditor.propTypes = {
  contributors: PropTypes.arrayOf(PropTypes.object),
  // Offered as shortcuts only; contributors are not constrained to this list.
  authors: PropTypes.arrayOf(PropTypes.object),
  onChange: PropTypes.func.isRequired,
  disabled: PropTypes.bool,
  // eslint-disable-next-line react/forbid-prop-types
  currentUser: PropTypes.object,
  // Returns a promise resolving to { authors: [...] } of collaborator records.
  fetchCollaborations: PropTypes.func,
};

TemplateContributorsEditor.defaultProps = {
  contributors: [],
  authors: [],
  disabled: false,
  currentUser: null,
  fetchCollaborations: null,
};

export default TemplateContributorsEditor;
