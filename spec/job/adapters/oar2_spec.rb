require 'spec_helper'
require 'ood_core/job/adapters/oar2'

require 'securerandom'

module Oar2Matchers
  class ToSMatch
    include RSpec::Matchers::Composable

    def initialize(matcher)
      @matcher = matcher
    end

    def matches?(value)
      values_match?(@matcher, value.to_s)
    end

    def failure_message
      ".to_s does not match #{description_of(@matcher)}"
    end

    def failure_message_when_negated
      ".to_s matches #{description_of(@matcher)}"
    end

    def description
      ".to_s matches #{description_of(@matcher)}"
    end
  end

  def to_s_match(matcher)
    ToSMatch.new(matcher)
  end

  class PathToFileWithContent
    include RSpec::Matchers
    include RSpec::Matchers::Composable

    def initialize(content)
      @expected_content = content
      @base_dir = ''
    end

    def matches?(path)
      @path = (Pathname.new(@base_dir) + path)
      f = @path.open(File::RDONLY)
      file_content = f.read
      f.close
      values_match?(@expected_content, file_content)
    end

    def failure_message
      "The content of #{@path} does not match #{description_of(@expected_content)}"
    end

    def failure_message_when_negated
      "The content of #{@path} matches #{description_of(@expected_content)}"
    end

    def from_dir(dir)
      @base_dir = dir
      self
    end

    def description
      "a path #{@base_dir.length.positive? ? "from #{@base_dir} " : ''}to a file with "\
      "content:\n#{description_of(@expected_content)}"
    end
  end

  def a_path_to_a_file_with_content(content)
    PathToFileWithContent.new(content)
  end

  class PathToExecutable
    include RSpec::Matchers::Composable

    def initialize
      @base_dir = ''
    end

    def matches?(path)
      @path = (Pathname.new(@base_dir) + path)
      @path.executable?
    end

    def failure_message
      "File #{@path} is not executable."
    end

    def failure_message_when_negated
      "File #{@path} is executable."
    end

    def from_dir(dir)
      @base_dir = dir
      self
    end

    def description
      "a path to a file executable#{@base_dir.length.positive? ? " from #{@base_dir}" : ''}"
    end
  end

  def a_path_to_an_executable_file
    PathToExecutable.new
  end

  class StringWithCapturesMatching
    include RSpec::Matchers
    include RSpec::Matchers::Composable

    def initialize(regexp, matchers)
      @regexp = regexp
      @matchers = matchers
      @matchers_results = []
      @bad_match_length = false
    end

    def matches?(string)
      @match_result = @regexp.match(string)
      return false unless @match_result

      unless @match_result.length - 1 == @matchers.length
        @bad_match_length = true
        return false
      end

      i = 1
      @matchers.each do |matcher|
        @matchers_results.append(values_match?(matcher, @match_result[i]))
        unless @matchers_results.last
          @failure_index = i
          return false
        end

        i += 1
      end
      true
    end

    def failure_message
      if @match_result
        "Group capture #{@failure_index} does not match #{description_of(matchers[@failure_index - 1])}."
      elsif @bad_match_length
        "Provided string matches #{@regexp} but groups count does not match the length of provided matchers."
      else
        "Provided string does not match #{@regexp}"
      end
    end

    def description
      desc = "Group captures of #{@regexp} match:\n"
      @matchers.each do |matcher|
        desc += "  - #{description_of(matcher)}"
      end
      desc
    end
  end

  def a_string_with_captures_matching(regexp, matchers)
    StringWithCapturesMatching.new(regexp, matchers)
  end

  class CommandWithArgs
    include RSpec::Matchers
    include RSpec::Matchers::Composable

    def initialize(command_name, positional_arguments, optional_arguments)
      @expected_command_name = command_name
      @expected_positional_arguments = positional_arguments
      @expected_optional_arguments = optional_arguments
      @expected_command_line = description_of(@expected_command_name)
      @expected_command_line << ' '
      @expected_command_line << description_of(@expected_positional_arguments)
      @expected_command_line << ' '
      @expected_command_line << description_of(@expected_optional_arguments)
    end

    def matches?(command_line)
      @command_line = command_line
      tokens = command_line.split(/\s+/)
      @positional_arguments = []
      @optional_arguments = []
      if tokens.length.positive?
        @command_name = tokens[0]
        i = 1
        while i < tokens.length
          if tokens[i][0] == '-'
            arg = [tokens[i]]
            i+=1
            if i < tokens.length
              unless tokens[i][0] == '-'
                arg.append(tokens[i])
                i+=1
              end
            end
            @optional_arguments.append(arg)
          else
            @positional_arguments.append(tokens[i])
            i+=1
          end
        end
      end
      values_match?(@expected_command_name, @command_name) &&\
        values_match?(@expected_positional_arguments, @positional_arguments) &&\
          values_match?(@expected_optional_arguments, @optional_arguments)
    end

    def failure_message
      "#{@command_line} does not match #{@expected_command_line}"
    end

    def description
      "a command line matching #{@expected_command_line}"
    end
  end

  class KadeployCommand
    include RSpec::Matchers
    include RSpec::Matchers::Composable
    SCRIPT_PATH_MATCHER = '([\/a-zA-Z0-9_\-\.]+)'.freeze

    def initialize(kadeploy_environment, script, workdir: nil, user: nil, version: nil, arch: nil)
      @expected_kadeploy_environment = kadeploy_environment
      @expected_script = script

      expected_optional_arguments = [[
        eq('-s').or(eq('--script')),
        PathToExecutable.new.and(
          PathToFileWithContent.new(
            StringWithCapturesMatching.new(
              # The .* matches any args required for the ssh command, that
              # would be too complicated to test here as it might require
              # contextual bash execution, such as `head -n 1 $OAR_NODEFILE`
              if workdir
                /^ssh .* "cd #{workdir};#{SCRIPT_PATH_MATCHER}"$/
              else
                /^ssh .* "?#{SCRIPT_PATH_MATCHER}"?$/
              end,
              [
                PathToExecutable.new.and(
                  PathToFileWithContent.new(@expected_script)
                )
              ]
            )
          )
        )
      ]]
      if user
        expected_optional_arguments.append([
          eq('-u').or(eq('--env-user')),
          user
        ])
      end
      if version
        expected_optional_arguments.append([
          '--env-version',
          version
        ])
      end
      if arch
        expected_optional_arguments.append([
          '--env-arch',
          arch
        ])
      end
      @command_matcher = CommandWithArgs.new(
        "kadeploy3",
        [@expected_kadeploy_environment],
        include(*expected_optional_arguments)
      )
    end

    def matches?(command)
      values_match?(@command_matcher, command)
    end

    def failure_message
      "Not a valid kadeploy command: #{@command_matcher.failure_message}"
    end

    def failure_message_when_negated
      "Valid kadeploy command: #{@command_matcher.failure_message_when_negated}"
    end

    def description
      "a command matching #{description_of(@command_matcher)}"
      # "a valid kadeploy command to deploy the #{@expected_kadeploy_environment} "\
      # "environment and execute the script #{description_of(@expected_script)}"
    end
  end

  def a_valid_kadeploy_command(environment, script, workdir: nil, user: nil, version: nil, arch: nil)
    KadeployCommand.new(environment, script, workdir:, user:, version:, arch:)
  end

  class Quoted
    include RSpec::Matchers
    include RSpec::Matchers::Composable

    def matches?(str)
      @str = str
      !@str.match(/(".*")|('.*')/).nil?
    end

    def failure_message
      "#{@str} is not enclosed in quotes"
    end

    def description
      "a string enclosed in quotes"
    end
  end

  def quoted(str_matcher = nil)
    return Quoted.new.and(str_matcher) if str_matcher
    Quoted.new
  end

  class OarProperties
    include RSpec::Matchers
    include RSpec::Matchers::Composable

    def initialize(oar_properties_matchers)
      @oar_properties_matchers = oar_properties_matchers
      @oar_properties_array_matcher = match_array(oar_properties_matchers)
    end

    def matches?(properties)
      clean_properties = properties.split(/\s+(?:(?:AND)|(?:and))\s+/)

      values_match?(@oar_properties_array_matcher, clean_properties)
    end

    def failure_message
      @oar_properties_array_matcher.failure_message
    end

    def description
      return '' if @oar_properties_matchers.empty?
      "valid SQL WHERE CLAUSE selecting properties matching #{description_of(@oar_properties_array_matcher)}"
    end
  end

  def oar_properties(oar_properties_matchers)
    OarProperties.new(oar_properties_matchers)
  end

  class OarResources
    include RSpec::Matchers
    include RSpec::Matchers::Composable

    def initialize(oar_properties_matcher, oar_hierarchy_matcher)
      @oar_properties_matcher = oar_properties_matcher
      @oar_hierarchy_matcher = oar_hierarchy_matcher
    end

    def matches?(string)
      pattern = <<~'REGEXP'
        (?:"|')? # Optional quote
        \s*+     # Possessive space matching until optional {
        (?:\{\s*(?<properties>.*?)\s*\})? # Optionally catches properties in brackets {}
                                          # Lazy .*? matcher is used to consume
                                          # as much surrounding spaces as possible.
                                          # Note that properties can include spaces.
        \s*+     # Possessive space matching until optional / and hosts
        (?<hierarchy>\/?[^\s"']*+) # Possessive matching of anything that does not end the resource specification
        \s*
        (?:"|')? # Optional quote
      REGEXP

      # The presence of quotes must be checked using the quoted matcher, here we
      # just remove them if present.
      @valid_resources = string.match(/#{pattern}/x)
      return false unless @valid_resources

      properties = @valid_resources[:properties]
      properties ||= ""

      unless values_match?(@oar_properties_matcher, properties)
        @bad_properties = true
        return false
      end

      unless values_match?(@oar_hierarchy_matcher, @valid_resources[:hierarchy])
        @bad_hierarchy = true
        return false
      end
      true
    end

    def failure_message
      return "Invalid OAR resources syntax." unless @valid_resources
      if @bad_properties
        return @oar_properties_matcher.failure_message
      end
      "OAR hierarchy does not match #{description_of(@oar_hierarchy_matcher)}"
    end

    def description
      msg = "valid OAR resources matching {#{description_of(@oar_properties_matcher)}}"
      msg += "#{description_of(@oar_hierarchy_matcher)}" unless @oar_hierarchy_matcher == ""
      msg
    end
  end

  def oar_resources(oar_properties_matchers, oar_hierarchy_matcher)
    quoted(OarResources.new(oar_properties_matchers, oar_hierarchy_matcher))
  end
end

describe OodCore::Job::Adapters::Oar2 do
  include Oar2Matchers

  let(:oar2) { double }
  # Subject
  subject(:adapter) { described_class.new(oar2: oar2) }

  describe "#info_all" do
    context "without running jobs" do
      before do
        allow(oar2).to receive(:oarnodes).and_return(
          File.read('spec/fixtures/output/oar2/oarnodes.json')
        )
        allow(oar2).to receive(:oarstat).and_return("")
      end

      it "returns empty list" do
        expect(adapter.info_all).to eq([])
      end
    end

    context "with running jobs" do
      before do
        allow(oar2).to receive(:oarnodes).and_return(
          File.read('spec/fixtures/output/oar2/oarnodes.json')
        )
        allow(oar2).to receive(:oarstat).and_return(
          File.read('spec/fixtures/output/oar2/oarstat.json')
        )
        allow(oar2).to receive(:current_time).and_return(1751554800)
      end

      it "returns job ids" do
        expect(adapter.info_all.collect(&:id)).to contain_exactly('10', '8', '11')
      end

      it "returns job status" do
        expect(adapter.info_all.collect { |info| [info.id, info.status] }).to contain_exactly(
          ['10', eq(:running)],
          ['8', eq(:queued)],
          ['11', eq(:running)]
        )
      end

      it "returns allocated nodes" do
        expect(adapter.info_all.collect { |info| [info.id, info.allocated_nodes] }).to contain_exactly(
          [
            '10',
            # TODO: test case when several nodes are assigned to the job
            [
              have_attributes(
                name: 'prod-2.metz.fake9999.fr',
                procs: 2
              )
            ]
          ],
          ['8', []],
          [
            '11',
            [
              have_attributes(
                name: 'fcm-2.metz.fake9999.fr',
                procs: 1
              )
            ]
          ]
        )
      end

      it "returns job name" do
        expect(adapter.info_all.collect { |info| [info.id, info.job_name] }).to contain_exactly(
          ['8', nil], ['10', 'test_job_1'], ['11', 'test_job_2']
        )
      end

      it "returns job owner" do
        expect(adapter.info_all.collect { |info| [info.id, info.job_owner] }).to contain_exactly(
          ['8', 'bob'], ['10', 'bob'], ['11', 'alice']
        )
      end

      it "returns accounting id" do
        expect(adapter.info_all.collect { |info| [info.id, info.accounting_id] }).to contain_exactly(
          ['8', 'silvergga'], ['10', 'silvergga'], ['11', 'goldgga']
        )
      end

      it "returns procs" do
        expect(adapter.info_all.collect { |info| [info.id, info.procs] }).to contain_exactly(
          ['8', 0], ['10', 2], ['11', 1]
        )
      end

      it "returns queue name" do
        expect(adapter.info_all.collect { |info| [info.id, info.queue_name] }).to contain_exactly(
          ['8', 'p1'], ['10', 'default'], ['11', 'default']
        )
      end

      it "returns wallclock time" do
        expect(adapter.info_all.collect { |info| [info.id, info.wallclock_time] }).to contain_exactly(
          ['8', 0], ['10', 200], ['11', 21]
        )
      end

      it "returns wallclock limit" do
        expect(adapter.info_all.collect { |info| [info.id, info.wallclock_limit] }).to contain_exactly(
          ['8', nil], ['10', 3600], ['11', 3600]
        )
      end

      it "returns cpu time" do
        expect(adapter.info_all.collect { |info| [info.id, info.cpu_time] }).to contain_exactly(
          ['8', 0], ['10', 400], ['11', 21]
        )
      end

      it "returns submission time" do
        expect(adapter.info_all.collect { |info| [info.id, info.submission_time] }).to contain_exactly(
          ['8', Time.at(1751554331)], ['10', Time.at(1751554599)], ['11', Time.at(1751554768)]
        )
      end

      it "returns dispatch time" do
        expect(adapter.info_all.collect { |info| [info.id, info.dispatch_time] }).to contain_exactly(
          ['8', nil], ['10', Time.at(1751554600)], ['11', Time.at(1751554779)]
        )
      end

      it "returns native" do
        native_jobs = JSON.parse(oar2.oarstat)
        expect(adapter.info_all.collect { |info| [info.id, info.native] }).to contain_exactly(
          ['8', native_jobs['8']],
          ['10', native_jobs['10']],
          ['11', native_jobs['11']]
        )
      end

      it "returns gpus" do
        expect(adapter.info_all.collect { |info| [info.id, info.gpus] }).to contain_exactly(
          ['8', 0], ['10', 0], ['11', 1]
        )
      end
    end
  end

  describe "#info_where_owner" do
    context "without running jobs" do
      before do
        allow(oar2).to receive(:oarnodes).and_return(
          File.read('spec/fixtures/output/oar2/oarnodes.json')
        )
        allow(oar2).to receive(:oarstat).with(['-u', 'bob']).and_return("")
      end

      it "returns empty list" do
        expect(adapter.info_where_owner('bob')).to eq([])
      end
    end

    context "with running jobs" do
      before do
        allow(oar2).to receive(:oarnodes).and_return(
          File.read('spec/fixtures/output/oar2/oarnodes.json')
        )
        allow(oar2).to receive(:oarstat).with(['-u', 'bob']).and_return(
          JSON.generate(
              JSON.parse(
                File.read('spec/fixtures/output/oar2/oarstat.json')
              ).filter { |key, value| value['owner'] == 'bob' }
            )
        )
        allow(oar2).to receive(:current_time).and_return(1751554800)
      end

      it "returns job ids" do
        expect(adapter.info_where_owner('bob').collect(&:id)).to contain_exactly('10', '8')
      end

      it "returns job status" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.status] }).to contain_exactly(
          ['10', eq(:running)],
          ['8', eq(:queued)]
        )
      end

      it "returns allocated nodes" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.allocated_nodes] }).to contain_exactly(
          [
            '10',
            # TODO: test case when several nodes are assigned to the job
            [
              have_attributes(
                name: 'prod-2.metz.fake9999.fr',
                procs: 2
              )
            ]
          ],
          ['8', []]
        )
      end

      it "returns job name" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.job_name] }).to contain_exactly(
          ['8', nil], ['10', 'test_job_1']
        )
      end

      it "returns job owner" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.job_owner] }).to contain_exactly(
          ['8', 'bob'], ['10', 'bob']
        )
      end

      it "returns accounting id" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.accounting_id] }).to contain_exactly(
          ['8', 'silvergga'], ['10', 'silvergga']
        )
      end

      it "returns procs" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.procs] }).to contain_exactly(
          ['8', 0], ['10', 2]
        )
      end

      it "returns queue name" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.queue_name] }).to contain_exactly(
          ['8', 'p1'], ['10', 'default']
        )
      end

      it "returns wallclock time" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.wallclock_time] }).to contain_exactly(
          ['8', 0], ['10', 200]
        )
      end

      it "returns wallclock limit" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.wallclock_limit] }).to contain_exactly(
          ['8', nil], ['10', 3600]
        )
      end

      it "returns cpu time" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.cpu_time] }).to contain_exactly(
          ['8', 0], ['10', 400]
        )
      end

      it "returns submission time" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.submission_time] }).to contain_exactly(
          ['8', Time.at(1751554331)], ['10', Time.at(1751554599)]
        )
      end

      it "returns dispatch time" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.dispatch_time] }).to contain_exactly(
          ['8', nil], ['10', Time.at(1751554600)]
        )
      end

      it "returns native" do
        native_jobs = JSON.parse(oar2.oarstat(['-u', 'bob']))
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.native] }).to contain_exactly(
          ['8', native_jobs['8']],
          ['10', native_jobs['10']]
        )
      end

      it "returns gpus" do
        expect(adapter.info_where_owner('bob').collect { |info| [info.id, info.gpus] }).to contain_exactly(
          ['8', 0], ['10', 0]
        )
      end
    end
  end

  describe "#cluster_info" do
    context "without running jobs" do
      # 6 Nodes in total
      # - 2 Suspected
      # 12 Cores total (2 by node)
      # 2 GPUs on each fcm node
      before do
        allow(oar2).to receive(:oarnodes).and_return(
          File.read('spec/fixtures/output/oar2/oarnodes.json')
        )
        allow(oar2).to receive(:oarstat).and_return('')
      end

      it "returns active nodes" do
        # Nodes that could be reserved (no job running)
        expect(adapter.cluster_info.active_nodes).to eq(0)
      end

      it "returns total nodes" do
        # Active nodes (excludes suspected nodes)
        expect(adapter.cluster_info.total_nodes).to eq(4)
      end

      it "returns active processors" do
        # Cores that can be reserved
        expect(adapter.cluster_info.active_processors).to eq(0)
      end

      it "returns total processors" do
        # Excludes cores from Suspected nodes
        expect(adapter.cluster_info.total_processors).to eq(8)
      end

      it "returns active gpus" do
        expect(adapter.cluster_info.active_gpus).to eq(0)
      end

      it "returns total gpus" do
        expect(adapter.cluster_info.total_gpus).to eq(4)
      end
    end

    shared_examples "examples with running jobs" do
      it "returns active nodes" do
        # Nodes that could be reserved (no job running)
        expect(adapter.cluster_info.active_nodes).to eq(2)
      end

      it "returns total nodes" do
        # Active nodes (excludes suspected nodes)
        expect(adapter.cluster_info.total_nodes).to eq(4)
      end

      it "returns active processors" do
        # Cores that can be reserved
        expect(adapter.cluster_info.active_processors).to eq(3)
      end

      it "returns total processors" do
        # Excludes cores from Suspected nodes
        expect(adapter.cluster_info.total_processors).to eq(8)
      end

      it "returns active gpus" do
        expect(adapter.cluster_info.active_gpus).to eq(1)
      end

      it "returns total gpus" do
        expect(adapter.cluster_info.total_gpus).to eq(4)
      end
    end

    context "with running jobs" do
      before do
        # 6 Nodes in total
        # - 2 Suspected
        # - 2 Reserved
        # 12 Cores total (2 by node)
        # - 3 Reserved (2 on fcm-1, 1 on fcm-2)
        # 2 GPUs on each fcm node
        # - 1 core attached to the GPU on node fcm-2 is reserved, others are free
        allow(oar2).to receive(:oarnodes).and_return(
          File.read('spec/fixtures/output/oar2/oarnodes.json')
        )
        allow(oar2).to receive(:oarstat).and_return(
          File.read('spec/fixtures/output/oar2/oarstat.json')
        )
      end

      include_examples "examples with running jobs"
    end

    context "with assigned resource ids that do not correspond to cores" do
      before do
        # 6 Nodes in total
        # - 2 Suspected
        # - 2 Reserved
        # 12 Cores total (2 by node)
        # - 3 Reserved (2 on fcm-1, 1 on fcm-2)
        # 2 GPUs on each fcm node
        # - 1 core attached to the GPU on node fcm-2 is reserved, others are free
        allow(oar2).to receive(:oarnodes).and_return(
          File.read('spec/fixtures/output/oar2/oarnodes.json')
        )
        # Adds an "unknown" resource id to job 10
        oarstat = JSON.parse(
          File.read('spec/fixtures/output/oar2/oarstat.json')
        )
        oarstat["10"]["assigned_resources"] << 666
        allow(oar2).to receive(:oarstat).and_return(
          JSON.dump(oarstat)
        )
      end

      include_examples "examples with running jobs"
    end
  end

  describe "#submit" do
    before do
      @home = ENV['HOME']
      ENV['HOME'] = '/tmp'
      allow(oar2).to receive(:oarsub).and_return(JSON.generate({ 'job_id' => '12' }))
    end

    after do
      ENV['HOME'] = @home
    end

    let(:script) do
      <<~SCRIPT
        echo "Hello World" > test_file
      SCRIPT
    end

    it 'submits a job with default parameters' do
      expect(adapter.submit(OodCore::Job::Script.new(content: script))).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        [],
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job as hold' do
      expect(
        adapter.submit(OodCore::Job::Script.new(content: script, submit_as_hold: true))
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(['--hold']),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'does not support rerunnable' do
      expect { adapter.submit(OodCore::Job::Script.new(content: script, rerunnable: true)) }
        .to raise_error(OodCore::Job::Adapters::Oar2::NotImplementedError)
    end

    it 'does not yet implement job_environment' do
      expect { adapter.submit(OodCore::Job::Script.new(content: script, job_environment: { 'FOO' => 'BAR' })) }
        .to raise_error(OodCore::Job::Adapters::Oar2::NotImplementedError)
    end

    it 'submits a job with workdir' do
      test_workdir = Pathname.new(ENV['HOME']) + "test_dir_#{SecureRandom.alphanumeric(5)}"
      test_workdir.mkdir
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            workdir: test_workdir
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include([eq('--directory').or(eq('-d')), test_workdir]),
        a_path_to_an_executable_file.from_dir(test_workdir).and(
          a_path_to_a_file_with_content(script).from_dir(test_workdir)
        )
      )
    end

    it 'submits a job with email on started' do
      email = ['test.email@fake9999.fr', 'admin.test@fake9999.fr']
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            email: email,
            email_on_started: email
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(*email.map { |m| ['--notify', "[RUNNING]mail:#{m}"] }),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with email on terminated' do
      email = ['test.email@fake9999.fr', 'admin.test@fake9999.fr']
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            email: email,
            email_on_terminated: true
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(*email.map { |m| ['--notify', "[END,ERROR]mail:#{m}"] }),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with job name' do
      expect(
        adapter.submit(OodCore::Job::Script.new(content: script, job_name: 'test_job_name'))
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include([eq('-n').or(eq('--name')), 'test_job_name']),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with shell path' do
      shell = '/usr/local/bin/custom_shell'
      expect(
        adapter.submit(OodCore::Job::Script.new(content: script, shell_path: shell))
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        [],
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content("#!#{shell}\n#{script}")
        )
      )
    end

    it 'does not support input path' do
      expect { adapter.submit(OodCore::Job::Script.new(content: script, input_path: '/custom/stdin')) }
        .to raise_error(OodCore::Job::Adapters::Oar2::NotImplementedError)
    end

    it 'submits a job with output path' do
      out = '/custom/stdout'
      expect(
        adapter.submit(OodCore::Job::Script.new(content: script, output_path: out))
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(['-O', to_s_match(out)]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with error path' do
      err = '/custom/stderr'
      expect(
        adapter.submit(OodCore::Job::Script.new(content: script, error_path: err))
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(['-E', to_s_match(err)]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'does not support reservation id' do
      expect { adapter.submit(OodCore::Job::Script.new(content: script, reservation_id: '14')) }
        .to raise_error(OodCore::Job::Adapters::Oar2::NotImplementedError)
    end

    it 'submits a job with queue' do
      queue = 'test_queue'
      expect(
        adapter.submit(OodCore::Job::Script.new(content: script, queue_name: queue))
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include([eq('-q').or(eq('--queue')), queue]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'ignores priority' do
      expect(
        adapter.submit(OodCore::Job::Script.new(content: script, priority: 10))
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        [],
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with start time' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            start_time: Time.new(2025, 5, 1, 13, 0, 12)
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include([eq('-r').or(eq('--reservation')), '2025-05-01 13:00:12']),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with wall time' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            wall_time: 10_749
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include([eq('-l').or(eq('--resource')), '",walltime=02:59:09"']),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with accounting id' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            accounting_id: 'awesome_gga'
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(['--project', 'awesome_gga']),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job array request as <index>' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            job_array_request: '7'
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(['--array', to_s_match('7')]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job array request as 0-<index>' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            job_array_request: '0-7'
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(['--array', to_s_match('7')]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'does not support job array requests as 5-<index>' do
      expect do
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            job_array_request: '5-7'
          )
        )
      end.to raise_error(OodCore::Job::Adapters::Oar2::NotImplementedError)
    end

    it 'does not support job array requests as 1,4,6' do
      expect do
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            job_array_request: '1,4,6'
          )
        )
      end.to raise_error(OodCore::Job::Adapters::Oar2::NotImplementedError)
    end

    it 'does not support job array requests as 1,4,6,8-<index>' do
      expect do
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            job_array_request: '1,4,6,8-12'
          )
        )
      end.to raise_error(OodCore::Job::Adapters::Oar2::NotImplementedError)
    end

    it 'submits a job with qos' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            qos: 'besteffort'
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include([eq('-t').or(eq('--type')), 'besteffort']),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with gpus per node' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            gpus_per_node: 4
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([match(/gpu_count\s*>=\s*4/)]), '')]
        ).or(
          include(
            [
                eq('-p').or(eq('--property')), quoted(oar_properties([match(/gpu_count\s*>=\s*4/)]))
            ]
          )
        ),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with cores' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            cores: 18
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include([eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/core=18")]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with native cores' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: { resources: { cores: 18 } }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include([eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/core=18")]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with native nodes' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: { resources: { nodes: 4 } }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include([eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/host=4")]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with native gpus' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: { resources: { gpus: 4 } }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), '/gpu=4')]
        ),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with native nodes and cores' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: { resources: { nodes: 4, cores: 8 } }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        # Checks correct ordering of resources
        include([eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/host=4/core=8")]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    # Checks correct ordering of resources
    it 'submits a job with native nodes and script cores' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            cores: 8,
            native: { resources: { nodes: 4 } }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        # Checks correct ordering of resources
        include([eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/host=4/core=8")]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with script cores and native gpus' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            cores: 8,
            native: { resources: { gpus: 4 } }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        # Checks correct ordering of resources
        include([eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/core=8/gpu=4")]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with native cores and gpus' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: { resources: { cores: 8, gpus: 4 } }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        # Checks correct ordering of resources
        include([eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/core=8/gpu=4")]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with native nodes and gpus' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: { resources: { nodes: 4, gpus: 8 } }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        # Checks correct ordering of resources
        include([eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/host=4/gpu=8")]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with native nodes, cores and gpus' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: { resources: { nodes: 4, cores: 8, gpus: 2 } }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        # Checks correct ordering of resources
        include([eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/host=4/core=8/gpu=2")]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    # Checks correct ordering of resources
    it 'submits a job with native nodes, script cores and native gpus' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            cores: 8,
            native: { resources: { nodes: 4, gpus: 2 } }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        # Checks correct ordering of resources
        include([eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/host=4/core=8/gpu=2")]),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with a single native oar type' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: { type: 'besteffort' }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include([eq('-t').or(eq('--type')), 'besteffort']),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with a multiple native oar types' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: { type: 'besteffort,inner=1234, ondemand' }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'besteffort'],
          [eq('-t').or(eq('--type')), 'inner=1234'],
          [eq('-t').or(eq('--type')), 'ondemand']
        ),
        a_path_to_an_executable_file.and(
          a_path_to_a_file_with_content(script)
        )
      )
    end

    it 'submits a job with a native kadeploy environment' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: { kadeploy: { environment: 'debian13-std-custom' } }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy']
        ),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    # Checks if core requirements is converted into the core_count >= *
    # property, as we can only reserve complete hosts in the kadeploy mode
    it 'submits a job with a native kadeploy environment and native cores' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: {
              resources: { cores: 8 },
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([match(/core_count\s*>=\s*8/)]), '')]
        ).or(include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-p').or(eq('--property')), quoted(oar_properties([match(/core_count\s*>=\s*8/)]))]
        )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    # Checks if gpus requirements is converted into the gpu_count >= *
    # property, as we can only reserve complete hosts in the kadeploy mode
    it 'submits a job with a native kadeploy environment and native gpus' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: {
              resources: { gpus: 4 },
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([match(/gpu_count\s*>=\s*4/)]), '')]
        ).or(include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-p').or(eq('--property')), quoted(oar_properties([match(/gpu_count\s*>=\s*4/)]))]
        )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    # Checks if core and gpus conditions are well combined into properties
    it 'submits a job with a native kadeploy environment, native cores and gpus per node' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            gpus_per_node: 4,
            native: {
              resources: { cores: 8 },
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [
            eq('-l').or(eq('--resource')),
            oar_resources(
              oar_properties([
                match(/core_count\s*>=\s*8/),
                match(/gpu_count\s*>=\s*4/)
              ]),
              '' 
            )
          ]
        ).or(include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [
            eq('-p').or(eq('--property')),
            quoted(oar_properties([
              match(/core_count\s*>=\s*8/),
              match(/gpu_count\s*>=\s*4/)
            ]))
          ]
        )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    # Checks if gpus requirements is converted into the gpu_count >= *
    # property, as we can only reserve complete hosts in the kadeploy mode. Also
    # checks that core_count >= and gpu_count >= conditions are well combined.
    it 'submits a job with a native kadeploy environment, native cores and gpus' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: {
              resources: { cores: 8, gpus: 4 },
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [
            eq('-l').or(eq('--resource')),
            oar_resources(
              oar_properties([
                match(/core_count\s*>=\s*8/),
                match(/gpu_count\s*>=\s*4/)
              ]),
              '' 
            )
          ]
        ).or(include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [
            eq('-p').or(eq('--property')),
            quoted(oar_properties([
              match(/core_count\s*>=\s*8/),
              match(/gpu_count\s*>=\s*4/)
            ]))
          ]
        )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    # Checks if core requirements is converted into the core_count >= *
    # property, as we can only reserve complete hosts in the kadeploy mode
    it 'submits a job with a native kadeploy environment and script cores' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            cores: 8,
            native: {
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([match(/core_count\s*>=\s*8/)]), "")]
        ).or(include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-p').or(eq('--property')), quoted(oar_properties(match(/core_count\s*>=\s*8/)))]
        )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    # Checks if core and gpus conditions are well combined into properties
    it 'submits a job with a native kadeploy environment, script cores and gpus per node' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            cores: 8,
            gpus_per_node: 4,
            native: {
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-l').or(eq('--resource')), oar_resources(
            oar_properties([
              match(/core_count\s*>=\s*8/),
              match(/gpu_count\s*>=\s*4/)
            ]),
            '' 
          )]
        ).or(include(
            [eq('-t').or(eq('--type')), 'deploy'],
            [eq('-p').or(eq('--property')), quoted(oar_properties([
                match(/core_count\s*>=\s*8/),
                match(/gpu_count\s*>=\s*4/)
              ]))
            ]
          )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    # Checks if gpus requirements is converted into the gpu_count >= *
    # property, as we can only reserve complete hosts in the kadeploy mode. Also
    # checks that core_count >= and gpu_count >= conditions are well combined.
    it 'submits a job with a native kadeploy environment, script cores and native gpus' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            cores: 8,
            native: {
              resources: { gpus: 4 },
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-l').or(eq('--resource')), oar_resources(
            oar_properties([
              match(/core_count\s*>=\s*8/),
              match(/gpu_count\s*>=\s*4/)
            ]),
            '' 
          )]
        ).or(include(
            [eq('-t').or(eq('--type')), 'deploy'],
            [eq('-p').or(eq('--property')), quoted(oar_properties([
                match(/core_count\s*>=\s*8/),
                match(/gpu_count\s*>=\s*4/)
              ]))
            ]
          )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    it 'submits a job with a native kadeploy environment, nodes and script cores' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            cores: 8,
            native: {
              resources: { nodes: 2 },
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([
            match(/core_count\s*>=\s*8/)
          ]), "/host=2")]
        ).or(include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-p').or(eq('--property')), quoted(oar_properties([
            match(/core_count\s*>=\s*8/)
          ]))],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/host=2")]
          )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    it 'submits a job with a native kadeploy environment, nodes and native cores' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: {
              resources: { nodes: 2, cores: 8 },
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([
            match(/core_count\s*>=\s*8/)
          ]), "/host=2")]
        ).or(include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-p').or(eq('--property')), quoted(oar_properties([
            match(/core_count\s*>=\s*8/)
          ]))],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/host=2")]
          )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    it 'submits a job with a native kadeploy environment, nodes and native gpus' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: {
              resources: { nodes: 2, gpus: 8 },
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([
            match(/gpu_count\s*>=\s*8/)
          ]), "/host=2")]
        ).or(include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-p').or(eq('--property')), quoted(oar_properties([
            match(/gpu_count\s*>=\s*8/)
          ]))],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/host=2")]
          )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    it 'submits a job with a native kadeploy environment, nodes, script cores and native gpus' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            cores: 8,
            native: {
              resources: { nodes: 2, gpus: 4 },
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([
            match(/core_count\s*>=\s*8/),
            match(/gpu_count\s*>=\s*4/)
          ]), "/host=2")]
        ).or(include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-p').or(eq('--property')), quoted(oar_properties([
            match(/core_count\s*>=\s*8/),
            match(/gpu_count\s*>=\s*4/)
          ]))],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/host=2")]
          )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    it 'submits a job with a native kadeploy environment, nodes and native cores' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: {
              resources: { nodes: 2, cores: 8 },
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([
            match(/core_count\s*>=\s*8/)
          ]), "/host=2")]
        ).or(include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-p').or(eq('--property')), quoted(oar_properties([
            match(/core_count\s*>=\s*8/)
          ]))],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/host=2")]
          )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    it 'submits a job with a native kadeploy environment, nodes, native cores and gpus' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: {
              resources: { nodes: 2, cores: 8, gpus: 4 },
              kadeploy: { environment: 'debian13-std-custom' }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([
            match(/core_count\s*>=\s*8/),
            match(/gpu_count\s*>=\s*4/)
          ]), "/host=2")]
        ).or(include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('-p').or(eq('--property')), quoted(oar_properties([
            match(/core_count\s*>=\s*8/),
            match(/gpu_count\s*>=\s*4/)
          ]))],
          [eq('-l').or(eq('--resource')), oar_resources(oar_properties([]), "/host=2")]
          )),
        a_valid_kadeploy_command('debian13-std-custom', script)
      )
    end

    it 'submits a job with a native kadeploy environment and a workdir' do
      test_workdir = Pathname.new(ENV['HOME']) + "test_dir_#{SecureRandom.alphanumeric(5)}"
      test_workdir.mkdir
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: { kadeploy: { environment: 'debian13-std-custom' } },
            workdir: test_workdir
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('--directory').or(eq('-d')), test_workdir]
        ),
        a_valid_kadeploy_command('debian13-std-custom', script, workdir: test_workdir)
      )
    end

    it 'submits a job with a native kadeploy environment and an env-user' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: {
              kadeploy: {
                environment: 'debian13-std-custom',
                env_user: "mock-user"
              }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
        ),
        a_valid_kadeploy_command('debian13-std-custom', script, user: "mock-user")
      )
    end

    it 'submits a job with a native kadeploy environment and an env-version' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: {
              kadeploy: {
                environment: 'debian13-std-custom',
                env_version: "2025112402"
              }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
        ),
        a_valid_kadeploy_command('debian13-std-custom', script, version: "2025112402")
      )
    end

    it 'submits a job with a native kadeploy environment and an env-arch' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: {
              kadeploy: {
                environment: 'debian13-std-custom',
                env_arch: "arm"
              }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
        ),
        a_valid_kadeploy_command('debian13-std-custom', script, arch: "arm")
      )
    end

    it 'submits a job with a native kadeploy environment and all env parameters' do
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: {
              kadeploy: {
                environment: 'debian13-std-custom',
                env_user: "mock-user",
                env_version: "2025112402",
                env_arch: "arm"
              }
            }
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
        ),
        a_valid_kadeploy_command('debian13-std-custom', script, user: "mock-user", version: "2025112402", arch: "arm")
      )
    end

    it 'submits a job with a native kadeploy environment, an env-user and a workdir' do
      test_workdir = Pathname.new(ENV['HOME']) + "test_dir_#{SecureRandom.alphanumeric(5)}"
      test_workdir.mkdir
      expect(
        adapter.submit(
          OodCore::Job::Script.new(
            content: script,
            native: {
              kadeploy: {
                environment: 'debian13-std-custom',
                env_user: "mock-user",
              }
            },
            workdir: test_workdir
          )
        )
      ).to eq('12')
      expect(oar2).to have_received(:oarsub).with(
        include(
          [eq('-t').or(eq('--type')), 'deploy'],
          [eq('--directory').or(eq('-d')), test_workdir]
        ),
        a_valid_kadeploy_command('debian13-std-custom', script, workdir: test_workdir, user: "mock-user")
      )
    end

    it 'does not support copy environment' do
      expect { adapter.submit(OodCore::Job::Script.new(content: script, copy_environment: true)) }
        .to raise_error(OodCore::Job::Adapters::Oar2::NotImplementedError)
    end
  end

  describe "#info" do
    context "without output from oarstat" do
      before do
        allow(oar2).to receive(:oarnodes).and_return(
          File.read('spec/fixtures/output/oar2/oarnodes.json')
        )
        allow(oar2).to receive(:oarstat).and_return('')
      end

      it "assumes the job has completed" do
        expect(adapter.info(12)).to have_attributes(
          { id: '12', status: eq(:completed) }
        )
      end
    end

    context "with output from oarstat" do
      before do
        allow(oar2).to receive(:oarnodes).and_return(
          File.read('spec/fixtures/output/oar2/oarnodes.json')
        )
        [10, 8, 11].each do |job_id|
          allow(oar2).to receive(:oarstat).with(['-j', job_id.to_s]).and_return(
            JSON.generate(
              JSON.parse(
                File.read('spec/fixtures/output/oar2/oarstat.json')
              ).filter { |key, _| key == job_id.to_s }
            )
          )
        end
        allow(oar2).to receive(:current_time).and_return(1751554800)
      end

      it "returns job id" do
        expect(adapter.info('10').id).to eq('10')
      end

      it "returns running job status" do
        expect(adapter.info('10').status).to eq(:running)
      end

      it "returns queued job status" do
        expect(adapter.info('8').status).to eq(:queued)
      end

      it "returns allocated nodes for a running job" do
        expect(adapter.info('10').allocated_nodes).to contain_exactly(
          # TODO: test case when several nodes are assigned to the job
          have_attributes(
            name: 'prod-2.metz.fake9999.fr',
            procs: 2
          )
        )
      end

      it "returns an empty allocated nodes list for a queued job" do
        expect(adapter.info('8').allocated_nodes).to eq([])
      end

      it "returns job name" do
        expect(adapter.info('10').job_name).to eq('test_job_1')
      end

      it "returns job owner" do
        expect(adapter.info('10').job_owner).to eq('bob')
      end

      it "returns accounting id" do
        expect(adapter.info('10').accounting_id).to eq('silvergga')
      end

      it "returns procs" do
        expect(adapter.info('10').procs).to eq(2)
      end

      it "returns queue name" do
        expect(adapter.info('8').queue_name).to eq('p1')
      end

      it "returns wallclock time" do
        expect(adapter.info('10').wallclock_time).to eq(200)
      end

      it "returns wallclock limit" do
        expect(adapter.info('10').wallclock_limit).to eq(3600)
      end

      it "returns cpu time" do
        expect(adapter.info('10').cpu_time).to eq(400)
      end

      it "returns submission time" do
        expect(adapter.info('10').submission_time).to eq(Time.at(1751554599))
      end

      it "returns dispatch time" do
        expect(adapter.info('10').dispatch_time).to eq(Time.at(1751554600))
      end

      it "returns native" do
        native_job = JSON.parse(oar2.oarstat(['-j', '10']))['10']
        expect(adapter.info('10').native).to eq(native_job)
      end

      it "returns gpus" do
        expect(adapter.info('11').gpus).to eq(1)
      end
    end

  end

  describe "#delete" do
    before do
      allow(oar2).to receive(:oardel).and_return(
        File.read('spec/fixtures/output/oar2/oarnodes.json')
      )
    end

    it "deletes a job" do
      adapter.delete('11')
      expect(oar2).to have_received(:oardel).with('11')
    end
  end

  describe "#status" do
    context "without output from oarstat" do
      before do
        allow(oar2).to receive(:oarnodes).and_return(
          File.read('spec/fixtures/output/oar2/oarnodes.json')
        )
        allow(oar2).to receive(:oarstat).and_return('')
      end

      it "assumes the job has completed" do
        expect(adapter.status(12)).to have_attributes(
          { state: eq(:completed) }
        )
      end
    end

    context "with output from oarstat" do
      before do
        allow(oar2).to receive(:oarnodes).and_return(
          File.read('spec/fixtures/output/oar2/oarnodes.json')
        )
        [10, 8, 11].each do |job_id|
          allow(oar2).to receive(:oarstat).with(['-j', job_id.to_s]).and_return(
            JSON.generate(
              JSON.parse(
                File.read('spec/fixtures/output/oar2/oarstat.json')
              ).filter { |key, _| key == job_id.to_s }
            )
          )
        end
      end

      it "returns running state" do
        expect(adapter.status('10')).to have_attributes({ state: :running })
      end

      it "returns waiting state" do
        expect(adapter.status('8')).to have_attributes({ state: :queued })
      end
    end
  end
end
