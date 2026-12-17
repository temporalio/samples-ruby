# frozen_string_literal: true

require 'test'
require 'external_storage/activities'
require 'external_storage/data_converter'
require 'external_storage/models'
require 'external_storage/process_document_workflow'
require 'securerandom'
require 'temporalio/testing'
require 'temporalio/worker'
require 'tmpdir'

module ExternalStorage
  class ProcessDocumentWorkflowTest < Test
    REFERENCE_MESSAGE_TYPE = 'temporal.api.sdk.v1.ExternalStorageReference'

    def run_workflow(root_dir, document_size_bytes)
      Temporalio::Testing::WorkflowEnvironment.start_local(
        data_converter: ExternalStorage.data_converter(root_dir:)
      ) do |env|
        worker = Temporalio::Worker.new(
          client: env.client,
          task_queue: "tq-#{SecureRandom.uuid}",
          workflows: [ProcessDocumentWorkflow],
          activities: [Activities::ExtractText, Activities::Summarize],
          workflow_payload_codec_thread_pool: Temporalio::Worker::ThreadPool.default
        )
        worker.run do
          handle = env.client.start_workflow(
            ProcessDocumentWorkflow, Models::Document.generate('report.txt', document_size_bytes),
            id: "wf-#{SecureRandom.uuid}", task_queue: worker.task_queue
          )
          yield handle.result, handle.fetch_history
        end
      end
    end

    def blob_files(root_dir)
      Dir.glob('**/*', base: root_dir).select { |entry| File.file?(File.join(root_dir, entry)) }
    end

    def test_large_payloads_are_offloaded_and_history_holds_references
      document_size_bytes = PAYLOAD_SIZE_THRESHOLD * 8
      Dir.mktmpdir('external-storage-e2e-') do |root_dir|
        run_workflow(root_dir, document_size_bytes) do |result, history|
          assert_operator(result.extracted_text.bytesize, :>=, document_size_bytes)
          refute_empty(blob_files(root_dir))

          start_input = history.events.find(&:workflow_execution_started_event_attributes)
                               .workflow_execution_started_event_attributes.input.payloads.first
          assert_equal(REFERENCE_MESSAGE_TYPE, start_input.metadata['messageType'])
          assert_operator(start_input.data.bytesize, :<, PAYLOAD_SIZE_THRESHOLD)

          activity_input = history.events.find(&:activity_task_scheduled_event_attributes)
                                  .activity_task_scheduled_event_attributes.input.payloads.first
          assert_equal(REFERENCE_MESSAGE_TYPE, activity_input.metadata['messageType'])
        end
      end
    end

    def test_payloads_below_threshold_stay_inline
      Dir.mktmpdir('external-storage-inline-') do |root_dir|
        run_workflow(root_dir, 256) do |result, _history|
          assert_equal('report.txt', result.document_name)
          assert_empty(blob_files(root_dir))
        end
      end
    end
  end
end
