require "ood_core/job/adapters/helper"

class OodCore::Job::Adapters::Oar2
  class Batch
    class Error < StandardError; end

    # The login node where the job is submitted via ssh
    # @example owens.osc.edu
    # @return [String] The login node
    attr_reader :submit_host

    # Wheter to use strict host checking when ssh to submit_host
    # @example false
    # @return [Bool]; true if empty
    attr_reader :strict_host_checking

    # @param submit_host [#to_s] Submits the job on a login node via ssh
    # @param strict_host_checking [Bool] Whether to use strict host checking when ssh to submit_host
    def initialize(submit_host: '', strict_host_checking: true)
      @submit_host          = submit_host.to_s
      @strict_host_checking = strict_host_checking
    end

    def oarnodes
      call('oarnodes', '-J')
    end

    def oarstat(args = [])
      call('oarstat', '-J', *args.flatten.map(&:to_s))
    end

    def oarsub(args, command)
      call('oarsub', '-J', *args.flatten.map(&:to_s), "\"#{command}\"")
    end

    def oardel(jobid, args = [])
      call('oardel', jobid.to_s, *args.flatten.map(&:to_s))
    end

    def current_time
      Time.now.to_i
    end

    private

    # Call a forked OAR2 command for a given cluster
    def call(cmd, *args, env: {}, stdin: '')
      cmd = OodCore::Job::Adapters::Helper.bin_path(cmd, nil, {})

      args  = args.map(&:to_s)

      cmd, args = OodCore::Job::Adapters::Helper.ssh_wrap(submit_host, cmd, args, strict_host_checking)
      o, e, s = Open3.capture3(env, cmd, *args.map(&:to_s), stdin_data: stdin.to_s)
      s.success? ? o : raise(Error, "#{o}\n#{e}")
    end
  end
end
