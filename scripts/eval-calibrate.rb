#!/usr/bin/env ruby
require "json"

# Independent local graders and blinded review tools can emit the same rating schema.
def read_ratings(path)
  rows = File.readlines(path, chomp: true).reject(&:empty?).map { |line| JSON.parse(line) }
  rows.each_with_object({}) do |row, index|
    id = row.fetch("id")
    score = row.fetch("score")
    raise ArgumentError, "Invalid or duplicate rating for #{id}" unless id.is_a?(String) &&
      !id.empty? && score.is_a?(Integer) && (1..5).cover?(score) && !index.key?(id)
    index[id] = score
  end
end

def compare(reference, candidate)
  pairs = reference.map { |id, expected| [expected, candidate.fetch(id)] }
  buckets = (1..5).to_a
  count = pairs.size
  agreement = pairs.count { |expected, actual| (expected >= 4) == (actual >= 4) }.fdiv(count)
  given = pairs.sum { |expected, actual| (expected - actual)**2 }.fdiv(count)
  expected = buckets.product(buckets).sum do |left, right|
    pairs.count { |pair| pair[0] == left } * pairs.count { |pair| pair[1] == right } * (left - right)**2
  end.fdiv(count**2)
  [agreement, expected.zero? ? nil : 1 - given / expected]
end

begin
  unless ARGV.size == 3
    abort "Usage: eval-calibrate.rb ADJUDICATED.jsonl HUMAN_SECOND.jsonl INDEPENDENT_JUDGE.jsonl"
  end
  consensus, human, judge = ARGV.map { |path| read_ratings(path) }
  raise ArgumentError, "Use at least 150 adjudicated examples with at least 30 pass and 30 fail labels" unless
    consensus.size >= 150 && consensus.values.count { |rating| rating >= 4 } >= 30 &&
    consensus.values.count { |rating| rating < 4 } >= 30
  raise ArgumentError, "Missing ratings on the blinded overlap" unless human.size >= 50 &&
    (human.keys - consensus.keys).empty? && judge.keys.sort == consensus.keys.sort
  human_agreement, human_kappa = compare(consensus.select { |id, _| human.key?(id) }, human)
  judge_agreement, judge_kappa = compare(consensus, judge)
  disagreements = consensus.keys.select { |id| (consensus[id] >= 4) != (judge[id] >= 4) }
  passed = human_agreement >= 0.90 && judge_agreement >= 0.90 &&
           human_kappa && human_kappa >= 0.70 && judge_kappa && judge_kappa >= 0.70
  puts JSON.pretty_generate({
    "status" => passed ? "pass" : "fail",
    "count" => consensus.size,
    "humanOverlap" => human.size,
    "humanAgreement" => human_agreement,
    "humanWeightedKappa" => human_kappa,
    "judgeAgreement" => judge_agreement,
    "judgeWeightedKappa" => judge_kappa,
    "requiresReview" => disagreements
  })
  exit(passed ? 0 : 1)
rescue ArgumentError, KeyError, SystemCallError, JSON::ParserError => error
  warn "Incomplete calibration: #{error.message}"
  exit 2
end
