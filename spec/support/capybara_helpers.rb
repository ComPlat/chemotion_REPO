# frozen_string_literal: true

module CapybaraHelpers
  def find_bs_field(label, selector = 'label')
    find(selector, text: label).find(:xpath, '..').find('input')
  end

  # NumeralInputWithUnitsCompo ignores Capybara#set -- the value reaches the DOM but React
  # never commits it, so dependent amounts are not recalculated. Type it like a user does.
  def retype(field, value)
    field.click
    field.send_keys([:control, 'a'], value.to_s, :enter)
  end
end
