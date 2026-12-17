# frozen_string_literal: true

require 'temporalio/client'
require 'temporalio/env_config'
require 'temporalio/worker'
require_relative 'activities'
require_relative 'data_converter'
require_relative 'process_document_workflow'

args, kwargs = Temporalio::EnvConfig::ClientConfig.load_client_connect_options
args[0] ||= 'localhost:7233'
args[1] ||= 'default'

client = Temporalio::Client.connect(*args, **kwargs, data_converter: ExternalStorage.data_converter)

worker = Temporalio::Worker.new(
  client:,
  task_queue: 'external-storage-sample',
  workflows: [ExternalStorage::ProcessDocumentWorkflow],
  activities: [ExternalStorage::Activities::ExtractText, ExternalStorage::Activities::Summarize],
  workflow_payload_codec_thread_pool: Temporalio::Worker::ThreadPool.default
)

puts 'Starting worker (ctrl+c to exit)'
worker.run(shutdown_signals: ['SIGINT'])
