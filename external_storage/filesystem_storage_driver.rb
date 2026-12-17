# frozen_string_literal: true

require 'digest'
require 'fileutils'
require 'securerandom'
require 'temporalio/api'
require 'temporalio/converters'

module ExternalStorage
  # Storage driver that keeps offloaded payloads in a directory, named by the SHA-256 hash of their bytes.
  class FileSystemStorageDriver < Temporalio::Converters::StorageDriver
    KEY_LAYOUT_VERSION = 'v1'
    HASH_ALGORITHM = 'sha256'
    NULL_SEGMENT = 'null'
    MAX_SEGMENT_LENGTH = 120

    attr_reader :name

    def initialize(root_dir:, driver_name: 'sample.filesystemdriver')
      super()
      @root_dir = File.expand_path(root_dir)
      @name = driver_name
    end

    def type
      'sample.filesystemdriver'
    end

    def store(context, payloads)
      key_prefix = build_key_prefix(context.target)
      payloads.map do |payload|
        context.cancellation.check!
        store_payload(payload, key_prefix)
      end
    end

    def retrieve(context, claims)
      claims.map do |claim|
        context.cancellation.check!
        retrieve_payload(claim)
      end
    end

    private

    def store_payload(payload, key_prefix)
      payload_bytes = payload.to_proto
      hash_value = Digest::SHA256.hexdigest(payload_bytes)
      key = "#{key_prefix}/#{HASH_ALGORITHM}/#{hash_value}"

      begin
        write_if_absent(key, payload_bytes)
      rescue SystemCallError
        raise "FileSystemStorageDriver failed to store [root_dir=#{@root_dir}, key=#{key}]"
      end

      Temporalio::Converters::StorageDriverClaim.new(
        claim_data: { 'key' => key, 'hash_algorithm' => HASH_ALGORITHM, 'hash_value' => hash_value }
      )
    end

    def write_if_absent(key, payload_bytes)
      path = resolve_key(key)
      return if File.exist?(path)

      FileUtils.mkdir_p(File.dirname(path))
      temp_path = "#{path}.#{SecureRandom.uuid}.tmp"
      begin
        File.binwrite(temp_path, payload_bytes)
        File.rename(temp_path, path)
      rescue SystemCallError
        FileUtils.rm_f(temp_path)
        raise unless File.exist?(path)
      end
    end

    def retrieve_payload(claim)
      key = claim.claim_data['key']
      expected_hash = claim.claim_data['hash_value']
      raise "FileSystemStorageDriver claim is missing required field 'key'" unless key

      unless claim.claim_data['hash_algorithm'] == HASH_ALGORITHM && expected_hash
        raise "FileSystemStorageDriver claim [key=#{key}] must carry hash_algorithm '#{HASH_ALGORITHM}' and a " \
              'hash_value'
      end

      path = resolve_key(key)
      payload_bytes = begin
        File.binread(path)
      rescue SystemCallError
        raise "FileSystemStorageDriver failed to retrieve [root_dir=#{@root_dir}, key=#{key}]"
      end

      actual_hash = Digest::SHA256.hexdigest(payload_bytes)
      if actual_hash != expected_hash
        raise "FileSystemStorageDriver integrity check failed [key=#{key}]: " \
              "expected #{HASH_ALGORITHM}:#{expected_hash}, got #{HASH_ALGORITHM}:#{actual_hash}"
      end

      Temporalio::Api::Common::V1::Payload.decode(payload_bytes)
    end

    def resolve_key(key)
      path = File.expand_path(key, @root_dir)
      unless path.start_with?("#{@root_dir}#{File::SEPARATOR}")
        raise "FileSystemStorageDriver refused a key that resolves outside root_dir [key=#{key}]"
      end

      path
    end

    def build_key_prefix(target)
      kind = case target
             when Temporalio::Converters::StorageDriverWorkflowInfo then 'wf'
             when Temporalio::Converters::StorageDriverActivityInfo then 'act'
             else return KEY_LAYOUT_VERSION
             end
      segments = [target.namespace, target.type, target.id, target.run_id].map { |value| safe_segment(value) }
      [KEY_LAYOUT_VERSION, kind, *segments].join('/')
    end

    def safe_segment(value)
      return NULL_SEGMENT if value.nil? || value.empty?

      escaped = value.b.gsub(/[^A-Za-z0-9._-]/n) { |byte| format('%%%02X', byte.ord) }
      escaped = escaped.gsub('.', '%2E') if ['.', '..'].include?(escaped)
      escaped[0, MAX_SEGMENT_LENGTH].force_encoding(Encoding::UTF_8)
    end
  end
end
