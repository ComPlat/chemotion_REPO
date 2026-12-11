# frozen_string_literal: true

# Compound data helper
module DownloadHelpers
  extend Grape::API::Helpers

  # Predefined instrument kinds for download filtering
  INSTRUMENT_KINDS = [
    'CHMO:0000470 | mass spectrometry (MS)',
    'CHMO:0000591 | nuclear magnetic resonance spectroscopy (NMR)',
    'CHMO:0000828 | infrared spectroscopy (IR)',
    'CHMO:0000830 | ultraviolet spectroscopy (UV)',
    'CHMO:0000634 | visible spectroscopy (VIS)',
    'CHMO:0000524 | gas chromatography (GC)'
  ].freeze

  # Mapping from simple input values to full CHMO kind values (arrays to support multiple kinds)
  INSTRUMENT_KIND_MAPPING = {
    'MS' => [
      'CHMO:0000470 | mass spectrometry (MS)',
      'CHMO:0000480 | electron ionisation mass spectrometry (EI-MS)',
      'CHMO:0000482 | electrospray ionisation mass spectrometry (ESMS)',
      'CHMO:0000498 | high-resolution mass spectrometry (HRMS)',
      'CHMO:0000563 | fast-atom bombardment mass spectrometry (FABMS)',
      'CHMO:0000726 | high resolution fast-atom bombardment mass spectrometry (HRFABMS)',
      'CHMO:0000736 | electrospray ionisation time-of-flight mass spectrometry (ESI TOF MS)',
      'CHMO:0002541 | high-resolution electrospray ionisation time-of-flight mass spectrometry (HR-ESI-TOF-MS)'
    ],
    'NMR' => [
      'CHMO:0000591 | nuclear magnetic resonance spectroscopy (NMR)',
      'CHMO:0000593 | 1H nuclear magnetic resonance spectroscopy (1H NMR)',
      'CHMO:0000592 | one-dimensional nuclear magnetic resonance spectroscopy (1D NMR)',
      'CHMO:0000598 | two-dimensional nuclear magnetic resonance spectroscopy (2D NMR)',
      'CHMO:0000594 | 11B nuclear magnetic resonance spectroscopy (11B NMR)',
      'CHMO:0000595 | 13C nuclear magnetic resonance spectroscopy (13C NMR)',
      'CHMO:0001150 | 1H--1H correlation spectroscopy (1H-1H COSY)',
      'CHMO:0000599 | correlation spectroscopy (COSY)',
      'CHMO:0002382 | double-quantum-filtered correlation spectroscopy (DQF-COSY)',
      'CHMO:0001146 | 1H--13C heteronuclear single quantum coherence (1H-13C HSQC)',
      'CHMO:0001148 | 1H--13C heteronuclear multiple bond coherence (13C-1H HMBC)',
      'CHMO:0000724 | one-dimensional nuclear Overhauser enhancement spectroscopy (1D NOESY)',
      'CHMO:0000725 | two-dimensional nuclear Overhauser enhancement spectroscopy (2D NOESY)',
      'CHMO:0001151 | 1H--1H nuclear Overhauser enhancement spectroscopy (1H-1H NOESY)',
      'CHMO:0001181 | 1H-1H only para-hydrogen spectroscopy correlation spectroscopy (1H-1H OPSY-COSY)',
      'CHMO:0000597 | 19F nuclear magnetic resonance spectroscopy (19F NMR)',
      'CHMO:0000739 | 31P nuclear magnetic resonance spectroscopy (31P NMR)',
      'CHMO:0000889 | proton-decoupled 31P nuclear magnetic resonance spectroscopy (31P{1H}-NMR)',
      'CHMO:0000596 | distortionless enhancement with polarization transfer (DEPT)'
    ],
    'UV-VIS' => ['CHMO:0000292 | ultraviolet-visible spectrophotometry (UV-VIS)'],
    'IR' => [
      'CHMO:0000630 | infrared absorption spectroscopy (IR)',
      'CHMO:0000763 | attenuated total reflectance Fourier transform infrared spectroscopy (ATR-FTIR)'
    ],
    'XRD' => [
      'CHMO:0000156 | X-ray diffraction (XRD)',
      'CHMO:0000159 | single crystal X-ray diffraction (single-crystal X-ray diffraction)'],
    'GC' => [
      'CHMO:0000524 | gas chromatography (GC)',
      'CHMO:0002135 | chiral stationary phase gas chromatography (CSP GC)'
    ],
    'EA' => ['CHMO:0001075 | elemental analysis (EA)'],
    'HPLC' => ['CHMO:0002136 | chiral stationary phase high-performance liquid chromatography (CSP HPLC)'],
    'CV' => ['CHMO:0000025 | cyclic voltammetry (CV)']
  }.freeze

  # Available input parameter values
  INSTRUMENT_TYPES = INSTRUMENT_KIND_MAPPING.keys.freeze

end
