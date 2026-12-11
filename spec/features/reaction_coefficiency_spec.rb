# frozen_string_literal: true

require 'rails_helper'

describe 'Coeffiency Reactions' do
  # Opens the reaction and sets its coefficients. The inputs need real keystrokes: React
  # never commits a Capybara#set, so the amounts are not recalculated.
  def set_coefficients(*values)
    find_by_id('tree-id-ELN Gate').click
    first('i.icon-reaction').click
    find('div.preview-table', text: reaction.short_label).click
    values.each_with_index { |value, i| retype(find_all("input[name='coefficient']")[i], value) }
  end

  let!(:user) do
    create(:user, first_name: 'Hallo', last_name: 'Complat', account_active: true, confirmed_at: Time.zone.now)
  end
  let(:reaction) { create(:reaction, status: 'Successful', short_label: 'Reaction1') }

  describe 'Coeffiency First Reaction' do
    let!(:m1) { create(:molecule, iupac_name: 'H', molecular_weight: 2) }
    let!(:m2) { create(:molecule, iupac_name: 'molecular oxygen', molecular_weight: 32) }
    let!(:m3) { create(:molecule, iupac_name: 'oxydane', molecular_weight: 18) }
    let(:material_first) do
      create(:sample, name: 'Material', target_amount_value: 0.004, molecule: m1, target_amount_unit: 'g',
                      real_amount_value: nil, real_amount_unit: 'g')
    end
    let(:material_second) do
      create(:sample, name: 'Material', target_amount_value: 0.032, molecule: m2, target_amount_unit: 'g',
                      real_amount_value: nil, real_amount_unit: 'g')
    end
    let(:product) do
      create(:sample, name: 'Product', molecule: m3, real_amount_value: 0.036, real_amount_unit: 'g',
                      target_amount_value: 0)
    end

    before do
      sign_in(user)
      fp = Rails.public_path.join('images', 'molecules', 'molecule.svg')
      svg_path = Rails.root.join('spec/fixtures/images/molecule.svg')
      `ln -s #{svg_path} #{fp} ` unless File.exist?(fp)

      col = Collection.find_by(user: user, label: 'ELN Gate')
      CollectionsSample.find_or_create_by!(sample: material_first, collection: col)
      CollectionsSample.find_or_create_by!(sample: material_second, collection: col)
      CollectionsSample.find_or_create_by!(sample: product, collection: col)

      CollectionsReaction.find_or_create_by!(reaction: reaction, collection: col)
      ReactionsStartingMaterialSample.create!(reaction: reaction, sample: material_first,
                                              reference: true, equivalent: 1)
      ReactionsStartingMaterialSample.create!(reaction: reaction, sample: material_second,
                                              reference: false, equivalent: 0.5035425483256437)
      ReactionsProductSample.create!(reaction: reaction, sample: product, equivalent: 0.10)
    end

    it 'Coeffiency 100%', js: true do
      # Not ported: #submit-reaction-btn is not reachable in the v3 detail panel.
      skip('feature spec not yet ported to the v3 repository UI')
      set_coefficients(2, 1, 2)
      find_by_id('submit-reaction-btn').click
      expect(find("input[name='yield']").value).to eq('100%')
    end

    it 'Coeffiency 50%', js: true do
      # Not ported: #submit-reaction-btn is not reachable in the v3 detail panel.
      skip('feature spec not yet ported to the v3 repository UI')
      set_coefficients(2, 1, 4)
      find_by_id('submit-reaction-btn').click
      expect(find("input[name='yield']").value).to eq('50%')
    end

    it 'Mass value is larger than possible', js: true do
      set_coefficients(2, 1, 1)
      messages = find_all('.notification-message', text: 'Experimental mass value is larger than possible')
      expect(messages.length).to be >= 1
    end
  end

  describe 'Coeffiency Second Reaction' do
    let!(:m1) { create(:molecule, iupac_name: 'sodimu(1+)', molecular_weight: 22.98) }
    let!(:m2) { create(:molecule, iupac_name: 'molecular chlorine', molecular_weight: 70.9) }
    let!(:m3) { create(:molecule, iupac_name: 'sodium chloride', molecular_weight: 58.44) }
    let(:material_first) do
      create(:sample, name: 'Material', target_amount_value: 30, molecule: m1, target_amount_unit: 'g',
                      real_amount_value: nil, real_amount_unit: 'g')
    end
    let(:material_second) do
      create(:sample, name: 'Material', target_amount_value: 20, molecule: m2, target_amount_unit: 'g',
                      real_amount_value: nil, real_amount_unit: 'g')
    end
    let(:product) do
      create(:sample, name: 'Product', molecule: m3, real_amount_value: 75, real_amount_unit: 'g',
                      target_amount_value: 0)
    end

    before do
      sign_in(user)
      fp = Rails.public_path.join('images', 'molecules', 'molecule.svg')
      svg_path = Rails.root.join('spec/fixtures/images/molecule.svg')
      `ln -s #{svg_path} #{fp} ` unless File.exist?(fp)

      col = Collection.find_by(user: user, label: 'ELN Gate')
      CollectionsSample.find_or_create_by!(sample: material_first, collection: col)
      CollectionsSample.find_or_create_by!(sample: material_second, collection: col)
      CollectionsSample.find_or_create_by!(sample: product, collection: col)

      CollectionsReaction.find_or_create_by!(reaction: reaction, collection: col)
      ReactionsStartingMaterialSample.create!(reaction: reaction, sample: material_first,
                                              reference: true, equivalent: 1)
      ReactionsStartingMaterialSample.create!(reaction: reaction, sample: material_second, reference: false,
                                              equivalent: 0.2162)
      ReactionsProductSample.create!(reaction: reaction, sample: product, equivalent: 0.98)
    end

    it 'Coeffiency 100%', js: true do
      # Not ported: #submit-reaction-btn is not reachable in the v3 detail panel.
      skip('feature spec not yet ported to the v3 repository UI')
      set_coefficients(2, 1, 2)
      find_by_id('submit-reaction-btn').click
      expect(find("input[name='yield']").value).to eq('98%')
    end

    it 'Coeffiency 50%', js: true do
      # Not ported: #submit-reaction-btn is not reachable in the v3 detail panel.
      skip('feature spec not yet ported to the v3 repository UI')
      set_coefficients(4, 2, 8)
      find_by_id('submit-reaction-btn').click
      expect(find("input[name='yield']").value).to eq('49%')
    end

    it 'Mass value is larger than possible', js: true do
      set_coefficients(4, 2, 2)
      messages = find_all('.notification-message', text: 'Experimental mass value is larger than possible')
      expect(messages.length).to be >= 1
    end
  end
end
