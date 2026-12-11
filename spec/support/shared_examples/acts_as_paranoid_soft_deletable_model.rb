# frozen_string_literal: true

# Shared specs for models with the `acts_as_paranoid` features.
RSpec.shared_examples 'acts_as_paranoid soft-deletable model' do
  it { is_expected.to have_db_column(:deleted_at) }

  describe 'has scopes' do
    it '.only_deleted' do
      expect(described_class).to respond_to(:only_deleted)
    end
    it '.with_deleted' do
      expect(described_class).to respond_to(:with_deleted)
    end
  end

  context 'deleting instance' do
    subject { create(described_class.to_s.underscore.to_sym) }

    it 'only soft-deletes' do
      # Build the record before opening the window. `change` would otherwise evaluate the
      # lazy subject on its first pass, putting creation inside the measured span -- and
      # creating a User costs ~7x its destroy, which is what used to blow the tolerance.
      subject
      started_at = Time.zone.now

      expect { subject.destroy }.to change { subject.deleted_at }.from(nil)

      # Bounded by the destroy itself rather than a fixed tolerance, so a slow runner cannot
      # fail this. The lower slack absorbs the coarser precision of the timestamp column.
      expect(subject.deleted_at).to be_between(started_at - 1.second, Time.zone.now)
    end
  end
end
