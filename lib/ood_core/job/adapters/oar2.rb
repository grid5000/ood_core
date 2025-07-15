require 'ood_core/job/adapter'
require 'ood_core/job/cluster_info'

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
              active_cores += 1
              active_nodes.add(available_cores[resource_id.to_s]['host'])
              active_gpus.add(available_cores[resource_id.to_s]['gpu'])
            end
          end
          active_gpus.delete(nil)

          ClusterInfo.new(
            active_nodes: active_nodes.length,
            total_nodes: total_nodes,
            active_processors: active_cores,
            total_processors: total_processors,
            active_gpus: active_gpus.length,
            total_gpus: total_gpus
          )
        end

        def info_all(attrs: nil)
          begin
            oarnodes = JSON.parse(@oar2.oarnodes)
          rescue JSON::ParserError
            oarnodes = {}
          end
          begin
            oarstat = JSON.parse(@oar2.oarstat)
          rescue JSON::ParserError
            oarstat = {}
          end
          info = []
          oarstat.each_value do |job|
            info.append(
              Info.new(
                id: job['id'],
                status: STATE_MAP[job['state']],
                allocated_nodes: allocated_nodes(oarnodes, job['assigned_resources']),
                job_name: job['name'],
                job_owner: job['owner'],
                accounting_id: job['project'],
                procs: procs(job),
                queue_name: job['queue'],
                wallclock_time: wallclock_time(job),
                wallclock_limit: job['walltime'],
                cpu_time: procs(job) * wallclock_time(job),
                submission_time: job['submission_time'],
                dispatch_time: dispatch_time(job),
                native: job,
                gpus: gpus(oarnodes, job['assigned_resources'])
              )
            )
          end
          info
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
      end
    end
  end
end
