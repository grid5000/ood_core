require "spec_helper"
require "ood_core/job/adapters/oar2"

describe OodCore::Job::Adapters::Oar2 do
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

  end
end
