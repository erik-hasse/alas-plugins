def codex_windows(limits)
  windows = {}
  %w[primary secondary].each do |key|
    window = limits[key]
    next unless window
    label = {300 => '5h', 10080 => '7d'}[window['windowDurationMins']]
    next unless label
    windows[label] = {used: window['usedPercent'], reset: window['resetsAt']&.*(1000)}
  end
  windows
end

def codex_reading
  exchange('codex', %w[app-server --listen stdio://]) do |input, output|
    input.puts JSON.generate(id: 1, method: 'initialize', params: {clientInfo: {name: 'alas_quotas', version: '2'}})
    reply = receive(output) { |m| m['id'] == 1 }
    raise IOError unless reply['result']
    input.puts JSON.generate(method: 'initialized')
    input.puts JSON.generate(id: 2, method: 'account/read', params: {refreshToken: false})
    reply = receive(output) { |m| m['id'] == 2 }
    account = reply.fetch('result').fetch('account')
    return {active: false} unless account && account['type'] == 'chatgpt' && account['planType'] != 'free'

    input.puts JSON.generate(id: 3, method: 'account/rateLimits/read', params: {})
    reply = receive(output) { |m| m['id'] == 3 }
    limits = reply.fetch('result').fetch('rateLimits')
    plan = limits['planType'] || account['planType']
    return {active: false} if [nil, 'free', 'unknown'].include?(plan)
    {windows: codex_windows(limits), observed: Time.now.to_i * 1000}
  end
end

if $PROGRAM_NAME == __FILE__
  begin
    puts JSON.generate(codex_reading)
  rescue Errno::ENOENT
    puts JSON.generate(active: false)
  rescue StandardError
    puts JSON.generate(error: 'Codex reported no account limits. Check your Codex CLI sign-in.')
  end
end
