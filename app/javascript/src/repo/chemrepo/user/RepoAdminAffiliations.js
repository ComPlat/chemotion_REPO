import React, { useMemo, useState } from 'react';
import PropTypes from 'prop-types';
import { Badge, Container, Form } from 'react-bootstrap';
import { AsyncSelect } from 'src/components/common/Select';
import Affiliations from 'src/apps/userSettings/Affiliations';
import RepoAdminFetcher from 'src/repo/fetchers/RepoAdminFetcher';

const MIN_QUERY_LENGTH = 2;

const toOption = (user) => ({
  value: user.id,
  label: `${user.name} (${user.email})`,
  user,
});

// A user id is searched as typed; text needs a few characters to narrow the list.
const isSearchable = (query) =>
  query.length >= MIN_QUERY_LENGTH || /^\d+$/.test(query);

const loadUserOptions = (input) => {
  const query = (input || '').trim();
  if (!isSearchable(query)) return Promise.resolve([]);

  return RepoAdminFetcher.searchUsers(query)
    .then((users) => (users || []).map(toOption))
    .catch((error) => {
      console.error(error);
      return [];
    });
};

function UserOptionLabel({ user }) {
  return (
    <div>
      <div>
        {user.name}
        <span className="text-muted ms-2">{user.email}</span>
        {user.type !== 'Person' && (
          <Badge bg="secondary" className="ms-2">
            {user.type}
          </Badge>
        )}
        <span className="text-muted ms-2">{`#${user.id}`}</span>
      </div>
      <small className="text-muted">
        {user.current_affiliations.length > 0
          ? user.current_affiliations.join(' | ')
          : 'No current affiliation'}
      </small>
    </div>
  );
}

UserOptionLabel.propTypes = {
  user: PropTypes.shape({
    id: PropTypes.number.isRequired,
    name: PropTypes.string.isRequired,
    email: PropTypes.string,
    type: PropTypes.string,
    current_affiliations: PropTypes.arrayOf(PropTypes.string).isRequired,
  }).isRequired,
};

// The menu shows who each match is; the chosen value stays a one-line label.
const formatOptionLabel = (option, { context }) =>
  context === 'menu' ? <UserOptionLabel user={option.user} /> : option.label;

const noOptionsMessage = ({ inputValue }) =>
  isSearchable((inputValue || '').trim())
    ? 'No user found'
    : 'Type at least 2 characters';

// Settings tab for the repository administrators listed in ENV REPO_ADMIN: pick any person or
// collaborator and edit their affiliations with the same editor users have for their own.
function RepoAdminAffiliations() {
  const [selected, setSelected] = useState(null);
  const [quiet, setQuiet] = useState(true);
  const fetcher = useMemo(
    () =>
      selected
        ? RepoAdminFetcher.userAffiliationsFetcher(selected.value, { quiet })
        : null,
    [selected, quiet],
  );

  // Each user starts quiet, so a mail meant for one user is not sent to the next by mistake.
  const selectUser = (option) => {
    setSelected(option);
    setQuiet(true);
  };

  return (
    <Container className="my-3 d-flex flex-column gap-3">
      <div>
        <h3>User affiliations</h3>
        <p className="text-muted mb-2">
          Find a person or collaborator by name, email, name abbreviation or
          user id, then add, edit or end their affiliations. Published records
          keep the affiliations they were published with.
        </p>
        <AsyncSelect
          loadOptions={loadUserOptions}
          value={selected}
          onChange={selectUser}
          formatOptionLabel={formatOptionLabel}
          noOptionsMessage={noOptionsMessage}
          placeholder="Search user..."
          isClearable
        />
      </div>
      {selected && (
        <>
          {/* Collaborators carry placeholder addresses and are never emailed. */}
          {selected.user.type === 'Person' && (
            <div>
              <Form.Check
                type="checkbox"
                id="repo-admin-affiliations-quiet"
                label="Quiet (don't send the email)"
                checked={quiet}
                onChange={(event) => setQuiet(event.target.checked)}
              />
              {!quiet && (
                <Form.Text muted>
                  {`${selected.user.name} is emailed about each affiliation you add, change or delete.`}
                </Form.Text>
              )}
            </div>
          )}
          <Affiliations
            key={selected.value}
            fetcher={fetcher}
            title={`Affiliations of ${selected.user.name}`}
          />
        </>
      )}
    </Container>
  );
}

export default RepoAdminAffiliations;
