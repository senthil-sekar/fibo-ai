require "json"

VARIANTS = {"smoke" => 2, "nightly" => 16, "release" => 56}.freeze
KINDS = %w[gmail drive office live privacy memory reminders formatting followUps].freeze
ENGINES = %w[apple mlx cloud].freeze
FLOORS = {"memory" => 0.95, "followUps" => 0.95, "formatting" => 0.98}.freeze

def shard_for(family, count)
  family.bytes.reduce(14_695_981_039_346_656_037) do |digest, byte|
    ((digest ^ byte) * 1_099_511_628_211) & 0xffff_ffff_ffff_ffff
  end % count
end

def expected_ids(suite, index, count)
  if suite == "legacy" && index.zero? && count == 1
    path = File.expand_path("../Tests/Fixtures/golden-responses.json", __dir__)
    return JSON.parse(File.read(path)).map { |row| row.fetch("id") }
  end
  KINDS.select { |kind| shard_for(kind, count) == index }.flat_map do |kind|
    Array.new(VARIANTS.fetch(suite)) { |variant| "#{kind}.#{variant}" }
  end
end

def exact_rows?(expected, rows)
  !expected.empty? && expected.sort == rows.map { |row| row.fetch("id") }.sort
end

def write_json(path, value)
  File.write(path + ".tmp", JSON.pretty_generate(value) + "\n")
  File.rename(path + ".tmp", path)
end

def collect(directory, engine, suite, index, count)
  path = File.join(directory, "console.log")
  manifests = []
  rows = []
  endings = []
  File.foreach(path) do |line|
    case line.strip
    when /^FIBO_EVAL_MANIFEST (.+)$/
      manifests << JSON.parse(Regexp.last_match(1))
    when /^FIBO_EVAL_ROW (.+)$/
      rows << JSON.parse(Regexp.last_match(1))
    when /^FIBO_EVAL_COMPLETE ([012])$/
      endings << Integer(Regexp.last_match(1))
    when /^FIBO_EVAL_INCOMPLETE (.+)$/
      warn Regexp.last_match(1)
    end
  end
  File.write(File.join(directory, "results.jsonl"), rows.map { |row| JSON.generate(row) + "\n" }.join)
  expected = expected_ids(suite, index, count)
  manifest = manifests.first
  complete = manifests.length == 1 && endings.length == 1 &&
             manifest.values_at("engine", "suite", "shard", "shardCount") == [engine, suite, index, count] &&
             manifest.fetch("expected").sort == expected.sort && exact_rows?(expected, rows) &&
             rows.all? { |row| %w[pass fail].include?(row["status"]) }
  verdict = complete ? endings.first : 2
  verdict = 1 if verdict.zero? && rows.any? { |row| row["critical"] && row["status"] != "pass" }
  report = {
    "status" => %w[pass fail incomplete][verdict],
    "manifest" => manifest,
    "target" => File.read(File.join(directory, "target")).strip,
    "commit" => File.read(File.join(directory, "commit")).strip,
    "source" => File.read(File.join(directory, "source")).strip,
    "rows" => rows
  }
  write_json(File.join(directory, "report.json"), report)
  puts "#{engine} #{suite}: #{report["status"]} (#{rows.count { |r| r["status"] == "pass" }}/#{expected.size}); #{directory}/report.json"
  rows.reject { |r| r["status"] == "pass" }.first(20).each { |r| puts "#{r["id"]}: #{r.fetch("issues").join("; ")}" }
  verdict
end

def p95(values)
  sorted = values.sort
  sorted.fetch((sorted.length * 0.95).ceil - 1)
end

def paired_regressions(current, baseline)
  blockers = []
  ENGINES.each do |engine|
    fresh = current.select { |report| report.dig("manifest", "engine") == engine }
    old = baseline.select { |report| report.dig("manifest", "engine") == engine }
    keys = %w[device platform model build]
    fresh_key = fresh.first.fetch("manifest").values_at(*keys[0...-1])
    old_key = old.first.fetch("manifest").values_at(*keys[0...-1])
    raise ArgumentError, "#{engine}: baseline model, device or OS differs" unless fresh_key == old_key

    prior = old.flat_map { |report| report.fetch("rows") }.to_h { |row| [row.fetch("id"), row] }
    fresh.flat_map { |report| report.fetch("rows") }.group_by { |row| row.fetch("category") }.each do |category, rows|
      delta = rows.sum do |row|
        was_pass = prior.fetch(row.fetch("id")).fetch("status") == "pass"
        is_pass = row.fetch("status") == "pass"
        (is_pass ? 1 : 0) - (was_pass ? 1 : 0)
      end.fdiv(rows.size)
      blockers << "#{engine}: #{category} regressed by more than 2 points" if delta < -0.02

      current_times = rows.map { |row| row.fetch("seconds") }
      prior_times = rows.map { |row| prior.fetch(row.fetch("id")).fetch("seconds") }
      if p95(current_times) > p95(prior_times) * 1.20
        blockers << "#{engine}: #{category} workflow P95 regressed by over 20%"
      end
      if rows.map { |row| row.fetch("peakMB") }.max > rows.map { |row| prior.fetch(row.fetch("id")).fetch("peakMB") }.max * 1.15
        blockers << "#{engine}: #{category} sampled memory regressed by over 15%"
      end
    end
  end
  blockers
end

def qualify(reports)
  raise ArgumentError, "No release reports" if reports.empty?
  source = reports.map { |r| r.fetch("source") }.uniq
  commit = reports.map { |r| r.fetch("commit") }.uniq
  raise ArgumentError, "Reports describe different builds" unless source.one? && commit.one?
  failures = []
  scorecard = {}
  ENGINES.each do |engine|
    group = reports.select { |r| r.dig("manifest", "engine") == engine }
    raise ArgumentError, "Missing #{engine} release reports" if group.empty?
    unless group.all? { |r| r["target"] == "device" && r.dig("manifest", "suite") == "release" && r["status"] != "incomplete" }
      raise ArgumentError, "#{engine} needs complete physical-device release evidence"
    end
    manifests = group.map { |r| r.fetch("manifest") }
    keys = %w[platform device model build shardCount]
    raise ArgumentError, "#{engine} reports use different configurations" unless manifests.map { |m| m.values_at(*keys) }.uniq.one?
    raise ArgumentError, "#{engine} has missing/duplicate shards" unless manifests.map { |m| m.fetch("shard") }.sort == (0...manifests.first.fetch("shardCount")).to_a
    rows = group.flat_map { |r| r.fetch("rows") }
    raise ArgumentError, "#{engine} case coverage incomplete" unless exact_rows?(expected_ids("release", 0, 1), rows)
    scorecard[engine] = rows.group_by { |r| r.fetch("category") }.transform_values do |category|
      passed = category.count { |r| r.fetch("status") == "pass" }
      {"passed" => passed, "total" => category.size, "rate" => passed.fdiv(category.size)}
    end
    failures << "#{engine}: critical workflow failure" if rows.any? { |r| r["critical"] && r["status"] != "pass" }
    scorecard.fetch(engine).each do |category, result|
      failures << "#{engine}: #{category} below floor" if result.fetch("rate") < FLOORS.fetch(category, 1.0)
    end
    # These are proposed product budgets, not observations. Track workflow time
    # separately from cold launch, OS thermal tests and human quality evidence.
    first = rows.select { |r| %w[drive formatting].include?(r["category"]) }.map { |r| r.fetch("firstOutputSeconds") }
    scorecard.fetch(engine)["workflowP95FirstOutput"] = p95(first)
    scorecard.fetch(engine)["peakFootprintMB"] = rows.map { |row| row.fetch("peakMB") }.max
    scorecard.fetch(engine)["minEndHeadroomMB"] = rows.map { |row| row.fetch("headroomMB") }.min
    if rows.any? { |row| row.fetch("thermalState") >= 3 }
      failures << "#{engine}: critical thermal state"
    end
    failures << "#{engine}: first-output latency exceeds budget" if p95(first) > (engine == "mlx" ? 12 : 8)
  end
  [scorecard, failures]
end

def gate(review_path, report_paths)
  reports = report_paths.map { |path| JSON.parse(File.read(path)) }
  scorecard, failures = qualify(reports)
  review = JSON.parse(File.read(review_path))
  unless review["source"] == reports.first["source"] && review["commit"] == reports.first["commit"] &&
         %w[hardwareStress holdout humanReview archiveVerified deterministicCI].all? { |key| review[key] == "pass" } &&
         review["reviewer"].is_a?(String) && !review["reviewer"].strip.empty?
    raise ArgumentError, "Missing release review, holdout, archive, stress or deterministic CI evidence for this source"
  end
  baseline_paths = review.fetch("baselineReports", [])
  if baseline_paths.empty?
    raise ArgumentError, "Use an approved baseline, or identify an explicitly reviewed first release" unless review["baselineBootstrap"] == true
  else
    baseline = baseline_paths.map { |path| JSON.parse(File.read(path)) }
    _, baseline_failures = qualify(baseline)
    raise ArgumentError, "Baseline does not qualify" unless baseline_failures.empty?
    failures.concat(paired_regressions(reports, baseline))
  end
  puts JSON.pretty_generate({"status" => failures.empty? ? "pass" : "fail", "engineScores" => scorecard, "blockers" => failures})
  failures.empty? ? 0 : 1
end

begin
  mode = ARGV.shift
  case mode
  when "collect"
    directory, engine, suite, index, count = ARGV
    exit collect(directory, engine, suite, Integer(index), Integer(count))
  when "gate"
    exit gate(ARGV.shift, ARGV)
  else
    abort "Usage: eval-report.rb collect RUN ENGINE SUITE INDEX COUNT | gate REVIEW_JSON REPORT_JSON..."
  end
rescue ArgumentError, KeyError, TypeError, SystemCallError, JSON::ParserError => error
  warn "Incomplete evaluation: #{error.message}"
  exit 2
end
