# frozen_string_literal: true

require 'test'
require 'external_storage/filesystem_storage_driver'
require 'temporalio/cancellation'
require 'temporalio/converters'
require 'tmpdir'

module ExternalStorage
  class FileSystemStorageDriverTest < Test
    WORKFLOW_TARGET = Temporalio::Converters::StorageDriverWorkflowInfo.new(
      namespace: 'default', id: 'doc-1', run_id: 'run-1', type: 'ProcessDocumentWorkflow'
    )

    def setup
      @root_dir = Dir.mktmpdir('external-storage-test-')
      @driver = FileSystemStorageDriver.new(root_dir: @root_dir)
    end

    def teardown
      FileUtils.rm_rf(@root_dir)
    end

    def store(payloads, driver: @driver, target: WORKFLOW_TARGET)
      context = Temporalio::Converters::StorageDriverStoreContext.new(
        target:, cancellation: Temporalio::Cancellation.new
      )
      driver.store(context, payloads)
    end

    def retrieve(claims, driver: @driver)
      context = Temporalio::Converters::StorageDriverRetrieveContext.new(cancellation: Temporalio::Cancellation.new)
      driver.retrieve(context, claims)
    end

    def to_payload(value)
      Temporalio::Converters::PayloadConverter.default.to_payload(value)
    end

    def from_payload(payload)
      Temporalio::Converters::PayloadConverter.default.from_payload(payload)
    end

    def blob_files
      Dir.glob('**/*', base: @root_dir).select { |entry| File.file?(File.join(@root_dir, entry)) }
    end

    def test_round_trips_payload_with_metadata
      original = to_payload({ 'text' => 'x' * 100_000, 'nested' => { 'flag' => true } })

      retrieved = retrieve(store([original])).first

      assert_equal(original, retrieved)
    end

    def test_returns_one_claim_per_payload_in_order
      claims = store(%w[first second third].map { |value| to_payload(value) })

      assert_equal(%w[first second third], retrieve(claims).map { |payload| from_payload(payload) })
    end

    def test_writes_identical_payloads_once
      payload = to_payload('the same bytes twice')

      first = store([payload]).first
      second = store([payload]).first

      assert_equal(first, second)
      assert_equal(1, blob_files.size)
    end

    def test_keys_blobs_under_storing_workflow
      claim = store([to_payload('keyed')]).first

      assert_match(%r{\Av1/wf/default/ProcessDocumentWorkflow/doc-1/run-1/sha256/\h{64}\z}, claim.claim_data['key'])
    end

    def test_uses_null_segment_for_missing_run_id
      target = Temporalio::Converters::StorageDriverWorkflowInfo.new(
        namespace: 'default', id: 'doc-1', type: 'ProcessDocumentWorkflow'
      )

      claim = store([to_payload('before the run exists')], target:).first

      assert_match(%r{/doc-1/null/sha256/}, claim.claim_data['key'])
    end

    def test_neutralizes_hostile_workflow_ids
      ['../../escape attempt', '..', '.', 'a/b'].each do |workflow_id|
        target = WORKFLOW_TARGET.with(id: workflow_id)

        claim = store([to_payload(workflow_id)], target:).first

        components = claim.claim_data['key'].split('/')
        refute_includes(components, '..')
        refute_includes(components, '.')
        assert_equal(workflow_id, from_payload(retrieve([claim]).first))
      end
    end

    def test_second_driver_instance_reads_what_first_wrote
      claim = store([to_payload('written by another process')]).first

      other_driver = FileSystemStorageDriver.new(root_dir: @root_dir)

      assert_equal('written by another process', from_payload(retrieve([claim], driver: other_driver).first))
    end

    def test_rejects_corrupted_blob
      claim = store([to_payload('will be corrupted')]).first
      File.write(File.join(@root_dir, claim.claim_data['key']), 'not the promised bytes')

      error = assert_raises(RuntimeError) { retrieve([claim]) }
      assert_match(/integrity check failed/, error.message)
    end

    def test_rejects_claim_that_escapes_root_dir
      claim = Temporalio::Converters::StorageDriverClaim.new(
        claim_data: { 'key' => '../../../etc/passwd', 'hash_algorithm' => 'sha256', 'hash_value' => 'f' * 64 }
      )

      error = assert_raises(RuntimeError) { retrieve([claim]) }
      assert_match(/resolves outside root_dir/, error.message)
    end

    def test_rejects_claim_without_hash
      claim = Temporalio::Converters::StorageDriverClaim.new(claim_data: { 'key' => 'v1/sha256/deadbeef' })

      error = assert_raises(RuntimeError) { retrieve([claim]) }
      assert_match(/hash_algorithm/, error.message)
    end
  end
end
