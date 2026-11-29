require 'rails_helper'

describe 'Webhook Agent requests', type: :request do
  let(:agent) do
    Agents::WebhookAgent.new(name: 'webhook', options: { 'secret' => 'foobar', 'payload_path' => '$.items' }).tap do |agent|
      agent.user = users(:bob)
      agent.save!
    end
  end

  # Handle exceptions as in production: rescue them and render public error pages
  # instead of raising or rendering the development debug page.
  before do
    allow(Rails.application).to receive(:env_config).and_wrap_original do |original|
      original.call.merge('action_dispatch.show_exceptions' => :all, 'action_dispatch.show_detailed_exceptions' => false)
    end
  end

  def post_json(body, secret: 'foobar')
    post "/users/#{users(:bob).id}/web_requests/#{agent.id}/#{secret}", params: body, headers: { 'CONTENT_TYPE' => 'application/json' }
  end

  it 'creates one event per object in a valid JSON body' do
    expect { post_json('{"items": [{"a": 1}, {"b": 2}]}') }.to change { agent.events.count }.by(2)
    expect(response).to have_http_status(201)
    expect(agent.events.reorder(:id).map(&:payload)).to eq([{ 'a' => 1 }, { 'b' => 2 }])
  end

  [
    ['an unterminated JSON body', '{"items": ['],
    ['a truncated JSON body', '{"items": [{"a": 1}'],
    ['a JSON body with a syntax error', '{"items": [{"a": 1},]}'],
    ['a JSON body that is not JSON', 'items=1'],
  ].each do |description, body|
    it "responds with 400 and creates no event for #{description}" do
      expect { post_json(body) }.not_to change { Event.count }
      expect(response).to have_http_status(400)
      expect(agent.reload.last_web_request_at).to be_nil
    end
  end

  it 'responds with 422 and creates no event when payload_path selects scalars' do
    expect { post_json('{"items": [1, "two", null]}') }.not_to change { Event.count }
    expect(response).to have_http_status(422)
    expect(response.body).to eq('Payload must be an object or an array of objects')
  end

  it 'rejects a wrong secret before looking at the payload' do
    expect { post_json('{"items": [1]}', secret: 'wrong') }.not_to change { Event.count }
    expect(response).to have_http_status(401)
  end
end
