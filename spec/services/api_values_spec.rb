# frozen_string_literal: true

require "rails_helper"

RSpec.describe ApiValues do
  it "maps every stored sex to M or F" do
    expect(%w[male M masculin gason].map { described_class.sex(_1) }).to all(eq("M"))
    expect(%w[female F féminin fanm].map { described_class.sex(_1) }).to all(eq("F"))
    expect(described_class.sex(nil)).to be_nil
  end

  it "maps Haitian in any language to Haitian and leaves others alone" do
    expect(%w[Haïtien Haïtienne Ayisyen haitian].map { described_class.nationality(_1) }).to all(eq("Haitian"))
    expect(described_class.nationality("Canadian")).to eq("Canadian")
    expect(described_class.nationality("")).to be_nil
  end
end
