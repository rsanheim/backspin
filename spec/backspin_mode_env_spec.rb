# frozen_string_literal: true

require "spec_helper"
require "stringio"

RSpec.describe "BACKSPIN_MODE environment variable" do
  around do |example|
    with_tmp_dir_for_backspin(&example)
  end

  context "explicit mode kwarg takes precedence over env var" do
    it "mode: :record overrides BACKSPIN_MODE=verify" do
      ENV["BACKSPIN_MODE"] = "verify"

      result = Backspin.run(["echo", "explicit wins"], name: "explicit_record", mode: :record)

      expect(result).to be_recorded
      expect(result.actual.stdout).to eq("explicit wins\n")
    end

    it "mode: :verify overrides BACKSPIN_MODE=record" do
      Backspin.run(["echo", "first"], name: "explicit_verify", mode: :record)

      ENV["BACKSPIN_MODE"] = "record"

      result = Backspin.run(["echo", "first"], name: "explicit_verify", mode: :verify)

      expect(result).to be_verified
    end
  end

  context "BACKSPIN_MODE forces mode for run" do
    it "forces record mode (re-records instead of verifying)" do
      Backspin.configuration.logger = nil
      Backspin.run(["echo", "original"], name: "env_record_run", mode: :record)

      ENV["BACKSPIN_MODE"] = "record"

      result = Backspin.run(["echo", "re-recorded"], name: "env_record_run")

      expect(result).to be_recorded
      expect(result.actual.stdout).to eq("re-recorded\n")
    end

    it "forces verify mode" do
      Backspin.run(["echo", "recorded"], name: "env_verify_run", mode: :record)

      ENV["BACKSPIN_MODE"] = "verify"

      result = Backspin.run(["echo", "recorded"], name: "env_verify_run")

      expect(result).to be_verified
    end
  end

  context "BACKSPIN_MODE forces mode for capture" do
    it "forces record mode (re-records instead of verifying)" do
      log = StringIO.new
      Backspin.configuration.logger = Logger.new(log, level: Logger::WARN)
      Backspin.capture("env_record_capture") do
        puts "original"
      end

      ENV["BACKSPIN_MODE"] = "record"

      result = Backspin.capture("env_record_capture") do
        puts "re-recorded"
      end

      expect(result).to be_recorded
      expect(result.actual.stdout).to eq("re-recorded\n")
      expect(log.string).to include("BACKSPIN_MODE=record", "env_record_capture.yml")
    end

    it "forces verify mode" do
      Backspin.capture("env_verify_capture") do
        puts "captured"
      end

      ENV["BACKSPIN_MODE"] = "verify"

      result = Backspin.capture("env_verify_capture") do
        puts "captured"
      end

      expect(result).to be_verified
    end
  end

  context "when BACKSPIN_MODE=record overwrites a record" do
    it "warns once per path without logging command data or changing the write" do
      ENV["BACKSPIN_MODE"] = "record"
      log = StringIO.new
      Backspin.configuration.logger = Logger.new(log, level: Logger::WARN)

      Backspin.run(["echo", "first-output"], name: "shared")
      expect(log.string).to be_empty

      result = Backspin.run(["echo", "second-output"], name: "shared", env: {"KEY" => "env-value"}, stdin: "input-data")
      expect(result).to be_recorded
      expect(result.verified?).to be_nil
      data = YAML.load_file(result.record_path)
      expect(data["record_count"]).to eq(2)
      expect(data.dig("snapshot", "stdout")).to eq("second-output\n")
      expect(log.string).to include("WARN", "BACKSPIN_MODE=record", "shared.yml")
      expect(log.string).not_to match(/first-output|second-output|env-value|input-data/)

      Backspin.run(["echo", "third"], name: "shared")
      expect(log.string.lines.size).to eq(1)
    end

    it "tracks capture and block runs together, but respects explicit modes" do
      ENV["BACKSPIN_MODE"] = " Record "
      log = StringIO.new
      Backspin.configuration.logger = Logger.new(log, level: Logger::WARN)

      Backspin.capture("block") { puts "first" }
      Backspin.capture("block", mode: :record) { puts "second" }
      Backspin.capture("block", mode: :verify) { puts "second" }
      expect(log.string).to be_empty

      result = Backspin.run(name: "block") { puts "third" }
      expect(result.actual.stdout).to eq("third\n")
      expect(log.string).to include("BACKSPIN_MODE=record", "block.yml")
    end

    it "keeps the warning out of an enclosing capture" do
      ENV["BACKSPIN_MODE"] = "record"
      Backspin.configuration.logger = Logger.new($stdout, level: Logger::WARN)
      Backspin.capture("inner") { puts "first" }

      expect {
        outer = Backspin.capture("outer") do
          Backspin.capture("inner") { puts "second" }
          puts "outer"
        end
        expect(outer.actual.stdout).to eq("outer\n")
      }.to output(/BACKSPIN_MODE=record/).to_stdout_from_any_process
    end

    it "ignores earlier runs, other directories and failed writes" do
      dir = Backspin.configuration.backspin_dir
      Backspin.capture("sample") { puts "old" }
      Backspin.reset_configuration!
      ENV["BACKSPIN_MODE"] = "record"
      log = StringIO.new
      Backspin.configuration.logger = Logger.new(log, level: Logger::WARN)

      Backspin.configuration.backspin_dir = dir
      Backspin.capture("sample") { puts "new" }
      expect {
        Backspin.capture("sample", filter: ->(_) { raise "failed" }) { puts "discard" }
      }.to raise_error("failed")
      Backspin.configuration.backspin_dir = dir.join("other")
      Backspin.capture("sample") { puts "other" }
      expect(log.string).to be_empty
    end
  end

  context "BACKSPIN_MODE=auto" do
    it "behaves the same as default (record then verify)" do
      ENV["BACKSPIN_MODE"] = "auto"

      result = Backspin.run(["echo", "auto"], name: "env_auto")
      expect(result).to be_recorded

      result = Backspin.run(["echo", "auto"], name: "env_auto")
      expect(result).to be_verified
    end
  end

  context "invalid values" do
    it "raises ArgumentError for invalid BACKSPIN_MODE" do
      ENV["BACKSPIN_MODE"] = "bogus"

      expect {
        Backspin.run(["echo", "hi"], name: "invalid_mode")
      }.to raise_error(ArgumentError, /Invalid BACKSPIN_MODE value: "bogus".*Allowed values: auto, record, verify/)
    end

    it "ignores an empty string" do
      ENV["BACKSPIN_MODE"] = ""

      result = Backspin.run(["echo", "empty"], name: "empty_env")

      expect(result).to be_recorded
    end

    it "ignores a whitespace-only string" do
      ENV["BACKSPIN_MODE"] = "   "

      result = Backspin.run(["echo", "whitespace"], name: "whitespace_env")

      expect(result).to be_recorded
    end
  end

  context "edge cases" do
    it "BACKSPIN_MODE=verify with no record raises RecordNotFoundError for run" do
      ENV["BACKSPIN_MODE"] = "verify"

      expect {
        Backspin.run(["echo", "missing"], name: "no_record_run")
      }.to raise_error(Backspin::RecordNotFoundError)
    end

    it "BACKSPIN_MODE=verify with no record raises RecordNotFoundError for capture" do
      ENV["BACKSPIN_MODE"] = "verify"

      expect {
        Backspin.capture("no_record_capture") do
          puts "missing"
        end
      }.to raise_error(Backspin::RecordNotFoundError)
    end

    it "works when logger is nil in auto mode" do
      Backspin.configure do |config|
        config.logger = nil
      end

      result = Backspin.run(["echo", "no logger"], name: "nil_logger_auto")

      expect(result).to be_recorded
    end

    it "works when logger is nil and mode resolves from env" do
      Backspin.run(["echo", "seed"], name: "nil_logger_env", mode: :record)

      Backspin.configure do |config|
        config.logger = nil
      end
      ENV["BACKSPIN_MODE"] = "verify"

      result = Backspin.run(["echo", "seed"], name: "nil_logger_env")

      expect(result).to be_verified
    end

    it "accepts case-insensitive values" do
      %w[RECORD Record record].each do |value|
        ENV["BACKSPIN_MODE"] = value

        result = Backspin.run(["echo", "case test"], name: "case_#{value}")

        expect(result).to be_recorded
      end
    end
  end
end
