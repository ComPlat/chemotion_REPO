# frozen_string_literal: true

module JsonLd
  # QUDT QuantityKind + Unit IRI constants used across ChemDCAT-AP serializers.
  # Source: http://qudt.org/vocab/quantitykind/ and https://qudt.org/vocab/unit/.
  module QudtUnits
    QK = {
      molar_mass:          'http://qudt.org/vocab/quantitykind/MolarMass',
      temperature:         'http://qudt.org/vocab/quantitykind/Temperature',
      mass:                'http://qudt.org/vocab/quantitykind/Mass',
      volume:              'http://qudt.org/vocab/quantitykind/Volume',
      density:             'http://qudt.org/vocab/quantitykind/Density',
      amount_of_substance: 'http://qudt.org/vocab/quantitykind/AmountOfSubstance',
      concentration:       'http://qudt.org/vocab/quantitykind/AmountOfSubstanceConcentration',
      dimensionless:       'http://qudt.org/vocab/quantitykind/Dimensionless',
    }.freeze

    UNIT = {
      gram_per_mol:        'https://qudt.org/vocab/unit/GM-PER-MOL',
      kelvin:              'https://qudt.org/vocab/unit/K',
      milligram:           'https://qudt.org/vocab/unit/MilliGM',
      milliliter:          'https://qudt.org/vocab/unit/MilliL',
      gram_per_milliliter: 'https://qudt.org/vocab/unit/GM-PER-MilliL',
      millimol:            'https://qudt.org/vocab/unit/MilliMOL',
      mol_per_liter:       'https://qudt.org/vocab/unit/MOL-PER-L',
      percent:             'https://qudt.org/vocab/unit/PERCENT',
      unitless:            'https://qudt.org/vocab/unit/UNITLESS',
    }.freeze
  end
end
