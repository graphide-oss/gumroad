# frozen_string_literal: true

require "zlib"

# Deterministic example-level sharding for parallel in-VM RSpec workers.
#
# Two modes:
#   RSPEC_SHARD=idx/total
#     Filters every loaded spec file's examples by Zlib.crc32(example_id) % total == idx.
#   RSPEC_SHARD_LARGE=idx/total + RSPEC_LARGE_FILES_LIST=/path/to/list
#     Only applies example-level sharding to files listed in RSPEC_LARGE_FILES_LIST;
#     every other passed file runs 100% of its examples on this worker.
#
# Every example's unique RSpec id ("./spec/..._spec.rb[1:2:3]") hashes into
# [0, total), so the union of 0/total..(total-1)/total is guaranteed to be
# 100% of examples with zero duplicates and zero drops.
shard_spec = ENV["RSPEC_SHARD"].to_s
large_spec = ENV["RSPEC_SHARD_LARGE"].to_s

if !shard_spec.empty?
  shard_idx, shard_total = shard_spec.split("/").map(&:to_i)
  raise ArgumentError, "Invalid RSPEC_SHARD=#{shard_spec.inspect}" unless shard_total > 0 && shard_idx >= 0 && shard_idx < shard_total

  RSpec.configure do |config|
    config.filter_run_excluding(
      example_group: lambda { |_group, metadata|
        id = "#{metadata[:rerun_file_path]}[#{metadata[:scoped_id]}]"
        (Zlib.crc32(id) % shard_total) != shard_idx
      }
    )
  end
elsif !large_spec.empty?
  shard_idx, shard_total = large_spec.split("/").map(&:to_i)
  raise ArgumentError, "Invalid RSPEC_SHARD_LARGE=#{large_spec.inspect}" unless shard_total > 0 && shard_idx >= 0 && shard_idx < shard_total

  large_files = {}
  list_path = ENV["RSPEC_LARGE_FILES_LIST"].to_s
  if !list_path.empty? && File.exist?(list_path)
    File.readlines(list_path, chomp: true).each do |line|
      next if line.empty?

      large_files[line.sub(%r{\A\./}, "")] = true
    end
  end

  RSpec.configure do |config|
    config.filter_run_excluding(
      example_group: lambda { |_group, metadata|
        rel = metadata[:rerun_file_path].to_s.sub(%r{\A\./}, "")
        next false unless large_files[rel]

        id = "#{metadata[:rerun_file_path]}[#{metadata[:scoped_id]}]"
        (Zlib.crc32(id) % shard_total) != shard_idx
      }
    )
  end
end
