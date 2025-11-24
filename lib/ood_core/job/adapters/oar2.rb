require 'ood_core/job/adapter'
require 'ood_core/job/cluster_info'

require 'json'
require 'securerandom'

module OodCore
  module Job
    class Factory
      def self.build_oar2(config)
        c = config.to_h.symbolize_keys
        submit_host          = c.fetch(:submit_host, '')
        strict_host_checking = c.fetch(:strict_host_checking, true)
        oar2 = Adapters::Oar2::Batch.new(
          submit_host: submit_host,
          strict_host_checking: strict_host_checking
        )
        Adapters::Oar2.new(oar2: oar2)
      end
    end

    module Adapters
      class Oar2 < Adapter
        class NotImplementedError < JobAdapterError; end

        require 'ood_core/job/adapters/oar2/batch'

        # Mapping of state codes for OAR2
        STATE_MAP = {
          'Waiting' => :queued,
          'Hold' => :suspended,
          'toLaunch' => :queued,
          'toError' => :running,
          'toAckReservation' => :queued,
          'Launching' => :running,
          'Running' => :running,
          'Suspended' => :suspended,
          'Finishing' => :running,
          'Terminated' => :completed,
          'Error' => :completed
        }.freeze

        def initialize(oar2: nil)
          super()
          @oar2 = oar2
        end

        def cluster_info
          begin
            oarnodes = JSON.parse(@oar2.oarnodes)
          rescue JSON::ParserError
            oarnodes = {}
          end
          available_cores = oarnodes.filter do |_, value|
            value['type'] == 'default' && value['state'] == 'Alive'
          end
          total_processors = available_cores.length
          active_cores = 0

          available_nodes = Set.new(available_cores.values.collect { |value| value['host'] })
          total_nodes = available_nodes.length
          active_nodes = Set.new

          available_gpus = Set.new(available_cores.values.collect { |value| value['gpu'] }).delete(nil)
          total_gpus = available_gpus.length
          active_gpus = Set.new

          begin
            oarstat = JSON.parse(@oar2.oarstat)
          rescue JSON::ParserError
            oarstat = {}
          end
          oarstat.each_value do |job|
            job['assigned_resources'].each do |resource_id|
              core = available_cores[resource_id.to_s]
              next unless core

              # Only if the resource corresponds to a core
              active_cores += 1
              active_nodes.add(core['host']) # A node is considered active if at least one of its cores is active
              active_gpus.add(core['gpu']) # nil if the core is not bound to a GPU
            end
          end
          active_gpus.delete(nil) # Removes nil value added for each core not bound to a GPU

          ClusterInfo.new(
            active_nodes: active_nodes.length,
            total_nodes: total_nodes,
            active_processors: active_cores,
            total_processors: total_processors,
            active_gpus: active_gpus.length,
            total_gpus: total_gpus
          )
        end

        ARRAY_RE = /^(?:0-)*(?<array>\d+)$/.freeze

        def submit(script, after: [], afterok: [], afternotok: [], afterany: [])
          unless after.empty? && afterok.empty? && afternotok.empty? && afterany.empty?
            raise NotImplementedError, 'Oar2 adapter does not support job dependencies.'
          end
          raise NotImplementedError, 'Oar2 adapter does not support rerunnable jobs.' if script.rerunnable
          if script.job_environment && !script.job_environment.empty?
            raise NotImplementedError, 'Oar2 adapter does not yet implement job environment'
          end
          raise NotImplementedError, 'Oar2 adapter does not support custom input streams' if script.input_path
          raise NotImplementedError, 'Oar2 adapter does not support reservation id' if script.reservation_id
          raise NotImplementedError, 'Oar2 adapter does not support copy environment' if script.copy_environment

          content = if script.shell_path.nil?
                      script.content
                    else
                      "#!#{script.shell_path}\n#{script.content}"
                    end
          rd_key = random_key
          script_file = subscript_file(script.workdir, rd_key)
          script_file.write(content)
          script_file.close
          command = script_file.path

          oar_args = []
          oar_args.append ['--directory', script.workdir] if script.workdir
          oar_args.append ['--hold'] if script.submit_as_hold
          if script.email_on_started
            script.email.each do |m|
              oar_args.append ['--notify', "[RUNNING]mail:#{m}"]
            end
          end
          if script.email_on_terminated
            script.email.each do |m|
              oar_args.append ['--notify', "[END,ERROR]mail:#{m}"]
            end
          end
          oar_args.append ['--name', script.job_name] if script.job_name
          oar_args.append ['-O', script.output_path] if script.output_path
          oar_args.append ['-E', script.error_path] if script.error_path
          oar_args.append ['--queue', script.queue_name] if script.queue_name
          oar_args.append ['--reservation', script.start_time.strftime('%Y-%m-%d %H:%M:%S')] if script.start_time

          resources = ''
          types = []
          properties = []
          if script.native
            nodes = script.native.dig(:resources, :nodes)
            native_cores = script.native.dig(:resources, :cores)
            native_gpus = script.native.dig(:resources, :gpus)
            kadeploy_environment = script.native.dig(:kadeploy, :environment)

            types = script.native[:type].delete(' ').split(',') if script.native[:type]

            resources += "/host=#{nodes}" if nodes
            if kadeploy_environment
              types.append('deploy')

              cd_workdir = ''
              cd_workdir = "cd #{script.workdir};" if script.workdir
              kadeploy_script_file = kadeploy_file(script.workdir, rd_key)
              kadeploy_script_file.write(
                <<~KADEPLOY
                  RETRY=0
                  HEAD_NODE=`head -n 1 $OAR_NODEFILE`
                  until ssh -o PasswordAuthentication=no $HEAD_NODE exit
                  do
                    RETRY=$RETRY+1
                    if [[ $RETRY == 10 ]]
                    then
                      echo "Could not connect to $HEAD_NODE after 10 tries, exiting." >&2
                      exit 1
                    fi
                    echo "Could not connect to $HEAD_NODE, retry in 5s." >&2
                    sleep 5
                  done
                  ssh -o PasswordAuthentication=no $HEAD_NODE "#{cd_workdir}#{command}"
                KADEPLOY
              )
              kadeploy_script_file.close
              if script.cores
                properties << "core_count >= #{script.cores}"
              elsif native_cores
                properties << "core_count >= #{native_cores}"
              end
              if native_gpus
                properties << "gpu_count >= #{native_gpus}"
              end
              command = "kadeploy3 #{kadeploy_environment} "
              user = script.native.dig(:kadeploy, :env_user)
              command += "-u #{user} " if user
              version = script.native.dig(:kadeploy, :env_version)
              command += "--env-version #{version} " if version
              arch = script.native.dig(:kadeploy, :env_arch)
              command += "--env-arch #{arch} " if arch
              command += "-s #{kadeploy_script_file.path}"
            else
              if native_cores
                resources += "/core=#{native_cores}"
              elsif script.cores
                resources += "/core=#{script.cores}"
              end
              if native_gpus
                resources += "/gpu=#{native_gpus}"
              end
            end
          else
            # No native
            resources += "/core=#{script.cores}" if script.cores
          end
          resources += ",walltime=#{format_walltime(script.wall_time)}" if script.wall_time

          oar_args.append ['--resource', "\"#{resources}\""] unless resources.empty?
          oar_args.append ['--project', script.accounting_id] if script.accounting_id
          types.each do |type|
            oar_args.append ['--type', type]
          end

          properties << "gpu_count >= #{script.gpus_per_node}" if script.gpus_per_node
          oar_args.append ['--property', "\"#{properties.join(" AND ")}\""] unless properties.empty?

          if script.job_array_request
            match_array = ARRAY_RE.match(script.job_array_request)
            unless match_array
              raise(
                NotImplementedError,
                'Oar2 adapter only supports continuous job array indexes starting at 0 (e.g. 8 or 0-12)'
              )
            end
            oar_args.append ['--array', match_array[:array].to_i]
          end
          oar_args.append ['--type', script.qos] if script.qos

          JSON.parse(@oar2.oarsub(oar_args, command))['job_id']
        end

        def info(id)
          begin
            oarnodes = JSON.parse(@oar2.oarnodes)
          rescue JSON::ParserError
            oarnodes = {}
          end
          begin
            oarstat = JSON.parse(@oar2.oarstat(['-j', id]))
          rescue JSON::ParserError
            return Info.new(id: id, status: :completed)
          end

          job_info(oarnodes, oarstat[id])
        end

        def info_all(attrs: nil)
          collect_info([])
        end

        def delete(id)
          @oar2.oardel(id)
        end

        def status(id)
          begin
            oarstat = JSON.parse(@oar2.oarstat(['-j', id]))
          rescue JSON::ParserError
            return Status.new(state: :completed)
          end
          Status.new(
            state: STATE_MAP[oarstat[id.to_s]['state']],
          )
        end

        def info_where_owner(owner, attrs: nil)
          collect_info(['-u', owner])
        end

        private

        def allocated_nodes(oarnodes, assigned_resources)
          allocated_cores = Hash.new(0)
          assigned_resources.each do |resource|
            allocated_cores[oarnodes[resource.to_s]['host']] = allocated_cores[oarnodes[resource.to_s]['host']] + 1
          end
          allocated_nodes = []
          allocated_cores.each do |host, procs|
            allocated_nodes.append({ name: host, procs: procs })
          end
          allocated_nodes
        end

        def gpus(oarnodes, assigned_resources)
          allocated_gpus = Set.new
          assigned_resources.each do |resource|
            gpu = oarnodes[resource.to_s]['gpu']
            allocated_gpus.add(gpu) if gpu
          end
          allocated_gpus.length
        end

        def wallclock_time(job)
          start_time = job['start_time']
          if start_time.positive?
            @oar2.current_time - start_time
          else
            0
          end
        end

        def dispatch_time(job)
          start_time = job['start_time']
          start_time if start_time.positive?
        end

        def procs(job)
          job['assigned_resources'].length
        end

        def random_key
          SecureRandom.alphanumeric(5)
        end

        def subscript_file(workdir, random_key)
          File.new(
            "#{workdir || ENV['HOME']}/ood.subscript.#{random_key}",
            File::CREAT | File::WRONLY,
            0o755
          )
        end

        def kadeploy_file(workdir, random_key)
          File.new(
            "#{workdir || ENV['HOME']}/ood.kadeploy.#{random_key}",
            File::CREAT | File::WRONLY,
            0o755
          )
        end

        def format_walltime(total_sec)
          total_sec_i = total_sec.to_i
          hours = total_sec_i / 3600
          minutes = (total_sec_i - hours * 3600) / 60
          seconds = total_sec_i - hours * 3600 - minutes * 60
          "#{hours < 10 ? '0' : ''}#{hours}:#{minutes < 10 ? '0' : ''}#{minutes}:#{seconds < 10 ? '0' : ''}#{seconds}"
        end

        def collect_info(oarstat_args = [])
          begin
            oarnodes = JSON.parse(@oar2.oarnodes)
          rescue JSON::ParserError
            oarnodes = {}
          end
          begin
            oarstat = JSON.parse(@oar2.oarstat(oarstat_args))
          rescue JSON::ParserError
            oarstat = {}
          end
          info = []
          oarstat.each_value do |job|
            info.append(job_info(oarnodes, job))
          end
          info
        end

        def job_info(oarnodes, job_hash)
          Info.new(
            id: job_hash['id'],
            status: STATE_MAP[job_hash['state']],
            allocated_nodes: allocated_nodes(oarnodes, job_hash['assigned_resources']),
            job_name: job_hash['name'],
            job_owner: job_hash['owner'],
            accounting_id: job_hash['project'],
            procs: procs(job_hash),
            queue_name: job_hash['queue'],
            wallclock_time: wallclock_time(job_hash),
            wallclock_limit: job_hash['walltime'],
            cpu_time: procs(job_hash) * wallclock_time(job_hash),
            submission_time: job_hash['submission_time'],
            dispatch_time: dispatch_time(job_hash),
            native: job_hash,
            gpus: gpus(oarnodes, job_hash['assigned_resources'])
          )
        end
      end
    end
  end
end
