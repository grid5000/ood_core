require "spec_helper"
require "ood_core/job/adapters/oar2"

describe OodCore::Job::Adapters::Oar2 do
  let(:oar2) { double }
  # Subject
  subject(:adapter) { described_class.new(oar2: oar2) }

  describe "#info_all" do
    it "implements info_all" do
      expect { adapter.info_all }.not_to raise_error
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
