import React from 'react';
import { Badge } from 'react-bootstrap';
import RepoConst from 'src/repo/chemrepo/common/RepoConst';

const StateLabel = state => {
  const stateStyle =
    {
      [RepoConst.P_STATE.REVIEWED]: 'info',
      [RepoConst.P_STATE.PENDING]: 'warning',
      [RepoConst.P_STATE.ACCEPTED]: 'success',
    }[state] || 'secondary';

  // Bootstrap's warning, info and success colours are too light for white text.
  const text = ['warning', 'info', 'success'].includes(stateStyle) ? 'dark' : undefined;
  return <Badge bg={stateStyle} text={text}>{state}</Badge>;
};

const StateLabelDetail = ({ state }) => {
  return (
    [
      RepoConst.P_STATE.REVIEWED,
      RepoConst.P_STATE.PENDING,
      RepoConst.P_STATE.ACCEPTED,
    ].includes(state) && StateLabel(state)
  );
};

export default StateLabel;
export { StateLabelDetail };
