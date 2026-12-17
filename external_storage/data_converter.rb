# frozen_string_literal: true

require 'temporalio/converters'
require_relative 'filesystem_storage_driver'

module ExternalStorage
  STORAGE_ROOT = ENV.fetch('EXTERNAL_STORAGE_DIR', File.expand_path('storage', __dir__))
  PAYLOAD_SIZE_THRESHOLD = 32 * 1024

  def self.data_converter(root_dir: STORAGE_ROOT)
    Temporalio::Converters::DataConverter.new(
      external_storage: Temporalio::Converters::ExternalStorage.new(
        drivers: [FileSystemStorageDriver.new(root_dir:)],
        payload_size_threshold: PAYLOAD_SIZE_THRESHOLD
      )
    )
  end
end
