# frozen_string_literal: true

require 'securerandom'
require 'temporalio/client'
require 'temporalio/env_config'
require_relative 'data_converter'
require_relative 'models'
require_relative 'process_document_workflow'

args, kwargs = Temporalio::EnvConfig::ClientConfig.load_client_connect_options
args[0] ||= 'localhost:7233'
args[1] ||= 'default'

client = Temporalio::Client.connect(*args, **kwargs, data_converter: ExternalStorage.data_converter)

document = ExternalStorage::Models::Document.generate('quarterly-report.txt', 1024 * 1024)
puts "Starting workflow with a #{document.content.bytesize} byte document"
puts "Payloads of #{ExternalStorage::PAYLOAD_SIZE_THRESHOLD} bytes or more are offloaded to " \
     "#{ExternalStorage::STORAGE_ROOT}"

workflow_id = "document-#{SecureRandom.uuid}"
handle = client.start_workflow(
  ExternalStorage::ProcessDocumentWorkflow, document,
  id: workflow_id, task_queue: 'external-storage-sample'
)
puts "Started workflow #{workflow_id}"

result = handle.result
puts "Summary: #{result.summary}"
puts "Received #{result.extracted_text.bytesize} bytes of extracted text"
puts
puts 'To see what the server actually stored, run:'
puts "  bundle exec ruby inspect.rb #{workflow_id}"
