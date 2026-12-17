# frozen_string_literal: true

require 'json/add/struct'

module ExternalStorage
  module Models
    FILLER = [
      'the quick brown fox jumps over the lazy dog',
      'invoice total due on receipt net thirty terms apply',
      'shipment manifest reviewed and countersigned by the depot',
      'all measurements recorded in metric units unless noted'
    ].freeze

    Document = Struct.new(:name, :content) do
      def self.generate(name, size_bytes)
        lines = []
        length = 0
        while length < size_bytes
          line = format('%<index>06d  %<text>s', index: lines.size, text: FILLER[lines.size % FILLER.size])
          lines << line
          length += line.bytesize + 1
        end
        new(name, lines.join("\n"))
      end
    end

    ProcessingResult = Struct.new(:document_name, :summary, :extracted_text)
  end
end
