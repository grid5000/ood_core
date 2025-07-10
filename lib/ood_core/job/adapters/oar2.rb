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
          []
        end
      end
    end
  end
end
