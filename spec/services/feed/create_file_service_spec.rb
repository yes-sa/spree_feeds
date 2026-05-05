require 'rails_helper'
require 'fileutils'
require 'pathname'

RSpec.describe SpreeFeeds::Feed::CreateFileService do
  let(:attributes) do
    {
      xml: '<xml>content</xml>',
      feed_name: 'test_feed',
      filepath: 'feeds/meta/file.xml'
    }
  end
  let(:service)   { described_class.new(attributes[:xml], attributes[:feed_name], attributes[:filepath]) }
  let(:fake_file) { instance_double(File) }
  let(:fake_root) { Pathname.new('/fake/root') }

  before do
    stub_const('Rails', class_double(Rails, root: fake_root, logger: instance_double(Logger, info: nil)))
    allow(FileUtils).to receive(:mkdir_p)
    allow(File).to receive(:new)
      .with("./tmp/#{attributes[:filepath]}", 'w')
      .and_return(fake_file)
    allow(fake_file).to receive(:sync=)
    allow(fake_file).to receive(:write)
    allow(fake_file).to receive(:close)
  end

  it 'creates the directory, writes XML to the file and closes the file' do
    service.call

    expect(FileUtils).to have_received(:mkdir_p)
      .with(fake_root.join("tmp/#{attributes[:feed_name]}"))
    expect(File).to have_received(:new)
      .with("./tmp/#{attributes[:filepath]}", 'w')
    expect(fake_file).to have_received(:sync=).with(true)
    expect(fake_file).to have_received(:write).with(attributes[:xml])
    expect(fake_file).to have_received(:close)
  end
end
