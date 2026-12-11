import React, { useCallback, useEffect, useRef, useState } from 'react';
import PropTypes from 'prop-types';
import { Badge, Button, Card, Spinner, Table } from 'react-bootstrap';
import RepositoryFetcher from 'src/repo/fetchers/RepositoryFetcher';

// Results of the data curation server for a reaction under review.
// Reviewers only: the API refuses everyone else.
const FINISHED = ['done', 'failed', 'error', 'timeout'];
const POLL_MS = 15000;
// LLM-based agents: their verdict can differ between runs of the same record
const UNSTABLE = ['amount', 'description', 'nmr'];

// agent.verdict comes from the server side (Repo::CurationHistory.verdict)
const BADGE = {
  clean: { bg: 'success' },
  flagged: { bg: 'danger' },
  abstained: { bg: 'light', text: 'dark' },
  error: { bg: 'secondary' },
};

const verdictBadge = (agent) => {
  const { bg, text } = BADGE[agent.verdict] || BADGE.error;
  return (
    <Badge bg={bg} text={text}>
      {agent.verdict || 'error'}
    </Badge>
  );
};

const statusText = (run) => {
  switch (run.status) {
    case 'pending':
      return 'waiting to be sent';
    case 'queued':
      return 'queued on the curation server';
    case 'running':
      return 'checking';
    case 'done':
      return `finished ${run.finished_at ? new Date(run.finished_at).toLocaleString() : ''}`;
    case 'timeout':
      return 'no result in time';
    default:
      return run.status;
  }
};

function RunResult({ run }) {
  const agents = Object.entries(run.agents || {});
  return (
    <>
      <div className="mb-2">
        <b>{`Run ${run.run}`}</b>
        {` (${run.trigger}, record ${run.record_id}): ${statusText(run)}`}
        {!FINISHED.includes(run.status) && (
          <Spinner animation="border" size="sm" className="ms-2" />
        )}
      </div>
      {run.error && <div className="text-danger mb-2">{run.error}</div>}
      {agents.length > 0 && (
        <Table size="sm" bordered className="mb-0 bg-white">
          <thead>
            <tr>
              <th>Check</th>
              <th>Verdict</th>
              <th>Reason</th>
            </tr>
          </thead>
          <tbody>
            {agents.map(([name, agent]) => (
              <tr key={name}>
                <td>
                  {name}
                  {UNSTABLE.includes(name) && (
                    <span
                      className="text-muted"
                      title="LLM-based, can vary between runs"
                    >
                      {' '}
                      *
                    </span>
                  )}
                </td>
                <td>{verdictBadge(agent)}</td>
                <td style={{ whiteSpace: 'pre-wrap' }}>
                  {agent.error || agent.reason}
                  {agent.notes?.length > 0 && (
                    <ul className="mb-0 mt-1 small">
                      {agent.notes.map((note) => (
                        <li key={note}>{note}</li>
                      ))}
                    </ul>
                  )}
                </td>
              </tr>
            ))}
          </tbody>
        </Table>
      )}
    </>
  );
}

RunResult.propTypes = { run: PropTypes.object.isRequired }; // eslint-disable-line react/forbid-prop-types

// state updates for an answer of the API: an error keeps the runs already shown
const failed = (error) => (data) => ({ ...data, error });
const answered = (json) => (json.error ? failed(json.error) : () => json);

export default function RepoCurationPanel({ reactionId, onFinished }) {
  const [data, setData] = useState(null);
  const [showHistory, setShowHistory] = useState(false);

  const load = useCallback(
    () =>
      RepositoryFetcher.fetchCuration(reactionId)
        .then((json) => setData(answered(json)))
        .catch(() => setData(failed('Could not load the curation results'))),
    [reactionId],
  );

  useEffect(() => {
    load();
  }, [load]);

  const runs = data?.runs || [];
  const latest = runs[runs.length - 1];
  const pending = latest && !FINISHED.includes(latest.status);

  // a run that finishes while the page is open wrote a review history entry:
  // reload the reaction, so the comment areas show it
  const wasPending = useRef(false);
  useEffect(() => {
    if (wasPending.current && !pending) onFinished();
    wasPending.current = !!pending;
  }, [pending, onFinished]);

  useEffect(() => {
    if (!pending) return undefined;
    const timer = setTimeout(load, POLL_MS);
    return () => clearTimeout(timer);
  }, [pending, data, load]);

  if (
    !data ||
    (!data.enabled && runs.length === 0 && !data.error) ||
    data.error === '401 Unauthorized'
  )
    return null;

  const rerun = () =>
    RepositoryFetcher.rerunCuration(reactionId)
      .then((json) => setData(answered(json)))
      .catch(() => setData(failed('Could not start another check')));

  return (
    <Card className="mb-3">
      <Card.Header className="d-flex align-items-center">
        <span className="me-auto">
          <i className="fa fa-check-square-o me-2" />
          Data curation (visible to reviewers only)
        </span>
        {data.enabled && (
          <Button size="sm" variant="light" onClick={rerun} disabled={pending}>
            <i className="fa fa-refresh me-1" />
            Check again
          </Button>
        )}
      </Card.Header>
      <Card.Body>
        {data.error && <div className="text-danger">{data.error}</div>}
        {!latest && !data.error && (
          <span className="text-muted">Not checked yet.</span>
        )}
        {latest && <RunResult run={latest} />}
        {latest?.agents && (
          <div className="text-muted small mt-1">
            * LLM-based check, can give a different verdict on another run; the
            reason wording always differs.
          </div>
        )}
        {runs.length > 1 && (
          <div className="mt-3">
            <Button
              size="sm"
              variant="link"
              className="p-0"
              onClick={() => setShowHistory(!showHistory)}
            >
              {showHistory
                ? 'Hide earlier runs'
                : `Show earlier runs (${runs.length - 1})`}
            </Button>
            {showHistory &&
              runs
                .slice(0, -1)
                .reverse()
                .map((run) => (
                  <div key={run.run} className="mt-3">
                    <RunResult run={run} />
                  </div>
                ))}
          </div>
        )}
      </Card.Body>
    </Card>
  );
}

RepoCurationPanel.propTypes = {
  reactionId: PropTypes.number.isRequired,
  onFinished: PropTypes.func,
};

RepoCurationPanel.defaultProps = { onFinished: () => {} };
