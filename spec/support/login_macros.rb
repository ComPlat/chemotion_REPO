# frozen_string_literal: true

module LoginMacros
  # Devise lands an authenticated user on the repository home page (`authenticated :user`
  # -> redirect('home')), which has no collection tree -- that lives in pages#mydb, where
  # nearly every feature spec wants to be. Pass `landing:` for anything else (e.g. '/admin').
  def sign_in(user, landing: '/mydb')
    visit root_path
    fill_in 'user_login', with: user.login
    fill_in 'user_password', with: user.password
    find('button[type="submit"]').click
    # Wait for the redirect: visiting too early cancels the sign-in request.
    expect(page).to have_no_field('user_password', wait: 10)
    visit landing if landing
  end
end
