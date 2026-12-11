import PropTypes from 'prop-types';
import React from 'react';
import { Button } from 'react-bootstrap';

function ContactEmail(props) {
  const { label, email, size } = props;
  const handleSendEmail = () => {
    window.location.href = `mailto:${email}`;
  };

  return (
    <Button
      size={size}
      onClick={handleSendEmail}
      variant='outline-primary'
      aria-label={label || `Send an email to ${email}`}
    >
      <i className="fa fa-envelope-o" aria-hidden="true" />
      {` ${label}`}
    </Button>
  );
}

ContactEmail.propTypes = {
  label: PropTypes.string,
  email: PropTypes.string,
  size: PropTypes.string,
};

ContactEmail.defaultProps = {
  label: 'Contact Us',
  email: 'chemotion-repository@lists.kit.edu',
  size: undefined,
};

export default ContactEmail;
