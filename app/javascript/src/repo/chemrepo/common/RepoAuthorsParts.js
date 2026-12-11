/* eslint-disable react/forbid-prop-types */
// Presentational pieces of the Authors & Reviewers modal (RepoReviewAuthorsModal). The review
// and the embargo page both render the contributor, the authors and the reviewers with these,
// so the two pages look alike; all state stays in the modal.
import React from 'react';
import PropTypes from 'prop-types';
import { Button, OverlayTrigger, Tooltip } from 'react-bootstrap';
import Select from 'react-select';
import SelectionField from 'src/repo/others/SelectionField';
import DeleteConfirmBtn from 'src/repo/others/DeleteConfirmBtn';
import { RorLink } from 'src/repo/repoHome/RepoCommon';

// Each part of a new affiliation needs this many characters before it can be added.
const MIN_AFF_LENGTH = 3;

// The keys of a person's new-affiliation form in the modal's `fields`.
export const affiliationFieldKeys = (fieldKey) => [
  `${fieldKey}@line_organization`,
  `${fieldKey}@line_department`,
  `${fieldKey}@line_country`,
];

// A department fits an organization it belongs to, and any organization when it names none.
export const fitsOrg = (department, org) => department.organization === org || !department.organization;

const selectPortalStyles = {
  menuPortal: (base) => ({ ...base, zIndex: 9999 }),
};

const initialsOf = (name) => {
  const words = (name || '').trim().split(/\s+/).filter(Boolean);
  if (words.length === 0) return '?';
  const first = words[0][0];
  const last = words.length > 1 ? words[words.length - 1][0] : '';
  return `${first}${last}`.toUpperCase();
};

function OrcidChip({ orcid }) {
  if (!orcid) return null;
  return (
    <a
      className="repo-authors-orcid"
      href={`https://orcid.org/${orcid}`}
      target="_blank"
      rel="noopener noreferrer"
      aria-label={`ORCID iD ${orcid} (opens in a new tab)`}
    >
      <img src="/images/wild_card/ORCIDiD_iconvector.svg" alt="" aria-hidden="true" />
      {orcid}
    </a>
  );
}

OrcidChip.propTypes = {
  orcid: PropTypes.string,
};

OrcidChip.defaultProps = {
  orcid: null,
};

export function Section({ id, icon, title, count, actions, children }) {
  return (
    <section className="repo-authors-section" aria-labelledby={id}>
      <header className="repo-authors-section__header">
        <h3 id={id} className="repo-authors-section__title">
          <i className={`fa ${icon}`} aria-hidden="true" />
          {title}
          {count != null && <span className="repo-authors-count">{count}</span>}
        </h3>
        {actions && <div>{actions}</div>}
      </header>
      {children}
    </section>
  );
}

Section.propTypes = {
  id: PropTypes.string.isRequired,
  icon: PropTypes.string.isRequired,
  title: PropTypes.string.isRequired,
  count: PropTypes.number,
  actions: PropTypes.node,
  children: PropTypes.node,
};

Section.defaultProps = {
  count: null,
  actions: null,
  children: null,
};

export function EmptyState({ children }) {
  return <p className="repo-authors-empty">{children}</p>;
}

EmptyState.propTypes = {
  children: PropTypes.node.isRequired,
};

export function CollaboratorPicker({
  inputId, options, value, onChange, onAdd, addLabel, hint,
}) {
  return (
    <div className="repo-authors-picker">
      <label htmlFor={inputId} className="repo-authors-picker__label">
        From my collaborators
      </label>
      <div className="repo-authors-picker__select">
        <Select
          inputId={inputId}
          isClearable
          isSearchable
          placeholder="Search by name…"
          noOptionsMessage={() => 'No collaborator left to add'}
          value={value}
          options={options}
          onChange={onChange}
          menuPortalTarget={document.body}
          styles={selectPortalStyles}
        />
      </div>
      <Button variant="success" disabled={!value} onClick={onAdd}>
        <i className="fa fa-plus me-1" aria-hidden="true" />
        {addLabel}
      </Button>
      {hint && <div className="repo-authors-picker__hint">{hint}</div>}
    </div>
  );
}

CollaboratorPicker.propTypes = {
  inputId: PropTypes.string.isRequired,
  options: PropTypes.arrayOf(PropTypes.shape({
    label: PropTypes.string,
    value: PropTypes.oneOfType([PropTypes.number, PropTypes.string]),
  })).isRequired,
  value: PropTypes.object,
  onChange: PropTypes.func.isRequired,
  onAdd: PropTypes.func.isRequired,
  addLabel: PropTypes.string.isRequired,
  hint: PropTypes.string,
};

CollaboratorPicker.defaultProps = {
  value: null,
  hint: null,
};

export function PersonRow({
  name, orcid, tag, onRemove, removeLabel, children,
}) {
  return (
    <div className="repo-authors-person">
      <div className="repo-authors-avatar" aria-hidden="true">{initialsOf(name)}</div>
      <div className="repo-authors-person__body">
        <div className="repo-authors-person__head">
          <span className="repo-authors-person__name">{name}</span>
          {tag && <span className="repo-authors-tag">{tag}</span>}
          <OrcidChip orcid={orcid} />
          {onRemove && (
            <div className="repo-authors-person__remove">
              <DeleteConfirmBtn
                label={name || ''}
                onClickYes={onRemove}
                tipPlacement="left"
                variant="light"
                ariaLabel={removeLabel}
              />
            </div>
          )}
        </div>
        {children}
      </div>
    </div>
  );
}

PersonRow.propTypes = {
  name: PropTypes.string,
  orcid: PropTypes.string,
  tag: PropTypes.string,
  onRemove: PropTypes.func,
  removeLabel: PropTypes.string,
  children: PropTypes.node,
};

PersonRow.defaultProps = {
  name: '',
  orcid: null,
  tag: null,
  onRemove: null,
  removeLabel: undefined,
  children: null,
};

const tooShort = (value) => value.length > 0 && value.length < MIN_AFF_LENGTH;

function AffiliationField({
  id, label, field, value, options, placeholder, isCreatable, onChange,
}) {
  return (
    <div>
      <label htmlFor={id} className="form-label">{label}</label>
      <SelectionField
        inputId={id}
        options={options}
        value={value}
        field={field}
        placeholder={placeholder}
        onChange={onChange}
        isCreatable={isCreatable}
      />
      {tooShort(value) && (
        <div className="invalid-feedback d-block">{`At least ${MIN_AFF_LENGTH} characters`}</div>
      )}
    </div>
  );
}

AffiliationField.propTypes = {
  id: PropTypes.string.isRequired,
  label: PropTypes.string.isRequired,
  field: PropTypes.string.isRequired,
  value: PropTypes.string.isRequired,
  options: PropTypes.arrayOf(PropTypes.object).isRequired,
  placeholder: PropTypes.string.isRequired,
  isCreatable: PropTypes.bool,
  onChange: PropTypes.func.isRequired,
};

AffiliationField.defaultProps = {
  isCreatable: false,
};

// The person's affiliations, each removable, and a form to add one more. The form fields are
// keyed `${fieldKey}@line_organization` etc. in the modal's `fields`.
export function AffiliationEditor({
  person, fieldKey, affiliations, rors, fields, countries, organizations, departments,
  formOpen, onToggleForm, onAdd, onDelete, onInputChange, onUseProfile, profileLoading, profileNote,
}) {
  const ids = person.affiliationIds || [];
  const idBase = `repo-aff-${fieldKey}`;
  const [orgKey, deptKey, countryKey] = affiliationFieldKeys(fieldKey);
  const org = fields[orgKey] || '';
  const dept = fields[deptKey] || '';
  const country = fields[countryKey] || '';
  const canAdd = [org, dept, country].every((v) => v.length >= MIN_AFF_LENGTH);
  const orgDepartments = org ? departments.filter((d) => fitsOrg(d, org)) : departments;
  const profileOwner = person.name ? `${person.name}'s` : 'their';
  const formLabel = person.name ? `New affiliation for ${person.name}` : 'New affiliation';

  return (
    <div className="repo-authors-affs">
      {ids.length > 0 ? (
        <ul className="repo-authors-affs__list">
          {ids.map((aid) => (
            <li key={aid} className="repo-authors-aff">
              <i className="fa fa-building-o repo-authors-aff__icon" aria-hidden="true" />
              <span className="repo-authors-aff__text">{affiliations[aid] || `Affiliation ${aid}`}</span>
              {rors[aid] && <RorLink rorId={rors[aid]} />}
              <OverlayTrigger
                placement="top"
                overlay={<Tooltip id={`${idBase}-rm-${aid}`}>Remove this affiliation</Tooltip>}
              >
                <Button
                  variant="link"
                  className="repo-authors-icon-btn"
                  aria-label={`Remove affiliation ${affiliations[aid] || aid}`}
                  onClick={() => onDelete(aid)}
                >
                  <i className="fa fa-times" aria-hidden="true" />
                </Button>
              </OverlayTrigger>
            </li>
          ))}
        </ul>
      ) : (
        <p className="repo-authors-affs__none">No affiliation yet</p>
      )}

      <div className="repo-authors-affs__actions">
        {!formOpen && (
          <Button variant="link" className="repo-authors-add-link" onClick={() => onToggleForm(true)}>
            <i className="fa fa-plus me-1" aria-hidden="true" />
            Add affiliation
          </Button>
        )}
        {onUseProfile && (
          <OverlayTrigger
            placement="top"
            overlay={(
              <Tooltip id={`${idBase}-profile`}>
                {`Replace these affiliations, and the ORCID iD, with those in ${profileOwner} profile`}
              </Tooltip>
            )}
          >
            <Button
              variant="link"
              className="repo-authors-add-link"
              disabled={profileLoading}
              onClick={onUseProfile}
            >
              <i className={`fa fa-refresh me-1${profileLoading ? ' fa-spin' : ''}`} aria-hidden="true" />
              Use profile affiliations
            </Button>
          </OverlayTrigger>
        )}
        <span
          className={`repo-authors-affs__note${profileNote ? ` repo-authors-affs__note--${profileNote.variant}` : ''}`}
          role="status"
        >
          {profileNote?.text}
        </span>
      </div>

      {formOpen && (
        <div className="repo-authors-aff-form" role="group" aria-label={formLabel}>
          <div className="repo-authors-aff-form__fields">
            <AffiliationField
              id={`${idBase}-org`}
              label="Organization"
              field={orgKey}
              value={org}
              options={organizations}
              placeholder="e.g. Karlsruhe Institute of Technology"
              onChange={onInputChange}
              isCreatable
            />
            <AffiliationField
              id={`${idBase}-dept`}
              label="Department"
              field={deptKey}
              value={dept}
              options={orgDepartments}
              placeholder="e.g. Institute of Organic Chemistry"
              onChange={onInputChange}
              isCreatable
            />
            <AffiliationField
              id={`${idBase}-country`}
              label="Country"
              field={countryKey}
              value={country}
              options={countries}
              placeholder="e.g. Germany"
              onChange={onInputChange}
            />
          </div>
          <div className="repo-authors-aff-form__actions">
            <Button variant="light" size="sm" onClick={() => onToggleForm(false)}>
              Cancel
            </Button>
            <Button variant="success" size="sm" disabled={!canAdd} onClick={onAdd}>
              <i className="fa fa-plus me-1" aria-hidden="true" />
              Add affiliation
            </Button>
          </div>
        </div>
      )}
    </div>
  );
}

AffiliationEditor.propTypes = {
  person: PropTypes.shape({
    name: PropTypes.string,
    affiliationIds: PropTypes.array,
  }).isRequired,
  fieldKey: PropTypes.string.isRequired,
  affiliations: PropTypes.object.isRequired,
  rors: PropTypes.object.isRequired,
  fields: PropTypes.object.isRequired,
  countries: PropTypes.arrayOf(PropTypes.object).isRequired,
  organizations: PropTypes.arrayOf(PropTypes.object).isRequired,
  departments: PropTypes.arrayOf(PropTypes.object).isRequired,
  formOpen: PropTypes.bool.isRequired,
  onToggleForm: PropTypes.func.isRequired,
  onAdd: PropTypes.func.isRequired,
  onDelete: PropTypes.func.isRequired,
  onInputChange: PropTypes.func.isRequired,
  // Null when no profile can be looked up for the person (RepoReviewAuthorsModal#canUseProfile).
  onUseProfile: PropTypes.func,
  profileLoading: PropTypes.bool,
  profileNote: PropTypes.shape({
    variant: PropTypes.oneOf(['success', 'warning', 'danger']),
    text: PropTypes.string,
  }),
};

AffiliationEditor.defaultProps = {
  onUseProfile: null,
  profileLoading: false,
  profileNote: null,
};
