# frozen_string_literal: true

require "zlib"

# Deterministic example-level sharding for parallel in-VM RSpec workers.
#
# Two modes:
#   RSPEC_SHARD=idx/total
#     Filters every loaded spec file's examples by Zlib.crc32(example.id) % total == idx.
#   RSPEC_SHARD_LARGE=idx/total + RSPEC_LARGE_FILES_LIST=/path/to/list
#     Only applies example-level sharding to files listed in RSPEC_LARGE_FILES_LIST;
#     every other passed file runs 100% of its examples on this worker.
#
# Hooks RSpec::Core::FilterManager#prune (which receives leaf RSpec::Core::Example
# objects directly), avoiding deprecated metadata subhash filters and guaranteeing
# that the union of 0/total..(total-1)/total is 100% of examples with zero drops.
module CiRSpecShard
  class << self
    def install!
      shard_spec = ENV["RSPEC_SHARD"].to_s
      large_spec = ENV["RSPEC_SHARD_LARGE"].to_s
      return if shard_spec.empty? && large_spec.empty?

      if !shard_spec.empty?
        @mode = :all
        @shard_idx, @shard_total = parse_shard(shard_spec, "RSPEC_SHARD")
      else
        @mode = :large_only
        @shard_idx, @shard_total = parse_shard(large_spec, "RSPEC_SHARD_LARGE")
        @large_files = load_large_files(ENV["RSPEC_LARGE_FILES_LIST"].to_s)
      end

      RSpec::Core::FilterManager.prepend(PrunePatch)
    end

    def include_example?(example)
      if @mode == :large_only
        rel = example.metadata[:rerun_file_path].to_s.sub(%r{\A\./}, "")
        return true unless @large_files[rel]
      end

      (Zlib.crc32(example.id) % @shard_total) == @shard_idx
    end

    private

    def parse_shard(value, name)
      idx, total = value.split("/").map(&:to_i)
      raise ArgumentError, "Invalid #{name}=#{value.inspect}" unless total > 0 && idx >= 0 && idx < total

      [idx, total]
    end

    def load_large_files(path)
      files = {}
      return files if path.empty? || !File.exist?(path)

      File.readlines(path, chomp: true).each do |line|
        next if line.empty?

        files[line.sub(%r{\A\./}, "")] = true
      end
      files
    end
  end

  module PrunePatch
    def prune(examples)
      super(examples).select { |example| CiRSpecShard.include_example?(example) }
    end
  end
end

CiRSpecShard.install!
