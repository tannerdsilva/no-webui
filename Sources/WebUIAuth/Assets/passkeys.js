(function () {
	'use strict';

	if (window.__webuiPasskeyBridge) { return; }
	window.__webuiPasskeyBridge = true;

	var BUTTON = '[data-webui-passkey]';
	var AUTOFILL = '[data-webui-passkey-autofill]';

	if (!window.PublicKeyCredential) {
		var unsupported = document.querySelectorAll(BUTTON + ',' + AUTOFILL);
		for (var i = 0; i < unsupported.length; i++) { unsupported[i].hidden = true; }
		return;
	}

	document.addEventListener('click', function (event) {
		var control = closest(event.target, BUTTON);
		if (!control) { return; }
		event.preventDefault();
		begin(control, false);
	});

	document.addEventListener('focusin', function (event) {
		var field = closest(event.target, AUTOFILL);
		if (!field || field.__webuiPasskeyBusy) { return; }
		field.__webuiPasskeyBusy = true;
		begin(field, true);
	});

	function closest(node, selector) {
		return node && node.closest ? node.closest(selector) : null;
	}

	function attribute(control, name) {
		return control.getAttribute(name);
	}

	function mode(control) {
		return attribute(control, 'data-webui-passkey')
			|| attribute(control, 'data-webui-passkey-autofill')
			|| 'signin';
	}

	function options(control) {
		var id = attribute(control, 'data-options');
		var holder = id ? document.getElementById(id) : null;
		if (!holder) { return null; }
		try {
			return JSON.parse(holder.textContent);
		} catch (error) {
			return null;
		}
	}

	function begin(control, conditional) {
		var parsed = options(control);
		if (!parsed) {
			control.__webuiPasskeyBusy = false;
			return fail(control, 'passkey options are missing');
		}
		var registration = mode(control) === 'register';
		var publicKey = decode(parsed, registration);
		var request;
		if (registration) {
			request = navigator.credentials.create({ publicKey: publicKey });
		} else if (conditional) {
			request = navigator.credentials.get({ publicKey: publicKey, mediation: 'conditional' });
		} else {
			request = navigator.credentials.get({ publicKey: publicKey });
		}
		request.then(function (credential) {
			control.__webuiPasskeyBusy = false;
			send(control, serialize(credential));
		}, function (error) {
			control.__webuiPasskeyBusy = false;
			var name = error && error.name ? error.name : '';
			if (conditional && (name === 'NotAllowedError' || name === 'AbortError')) { return; }
			fail(control, describe(name));
		});
	}

	function decode(parsed, registration) {
		parsed.challenge = bytes(parsed.challenge);
		if (registration) {
			if (parsed.user) { parsed.user.id = bytes(parsed.user.id); }
			credentialIDs(parsed.excludeCredentials);
		} else {
			credentialIDs(parsed.allowCredentials);
		}
		return parsed;
	}

	function credentialIDs(list) {
		if (!list) { return; }
		for (var i = 0; i < list.length; i++) { list[i].id = bytes(list[i].id); }
	}

	function bytes(text) {
		if (!text) { return new ArrayBuffer(0); }
		var padded = text.split('-').join('+').split('_').join('/');
		while (padded.length % 4 !== 0) { padded += '='; }
		var raw = window.atob(padded);
		var out = new Uint8Array(raw.length);
		for (var i = 0; i < raw.length; i++) { out[i] = raw.charCodeAt(i); }
		return out.buffer;
	}

	function base64(buffer) {
		if (!buffer) { return null; }
		var view = new Uint8Array(buffer);
		var raw = '';
		for (var i = 0; i < view.length; i++) { raw += String.fromCharCode(view[i]); }
		return window.btoa(raw).split('+').join('-').split('/').join('_').split('=').join('');
	}

	function serialize(credential) {
		var response = credential.response;
		var body = { clientDataJSON: base64(response.clientDataJSON) };
		if (response.attestationObject) {
			body.attestationObject = base64(response.attestationObject);
		} else {
			body.authenticatorData = base64(response.authenticatorData);
			body.signature = base64(response.signature);
			body.userHandle = response.userHandle ? base64(response.userHandle) : null;
		}
		body.transports = typeof response.getTransports === 'function' ? response.getTransports() : [];
		var rawId = base64(credential.rawId);
		return {
			id: rawId,
			rawId: rawId,
			type: 'public-key',
			clientExtensionResults: {},
			response: body
		};
	}

	function send(control, body) {
		var headers = { 'content-type': 'application/json' };
		var token = attribute(control, 'data-csrf');
		if (token) { headers['x-csrf-token'] = token; }
		window.fetch(attribute(control, 'data-endpoint'), {
			method: 'POST',
			credentials: 'same-origin',
			headers: headers,
			body: JSON.stringify(body)
		}).then(function (response) {
			return response.json();
		}).then(function (payload) {
			if (payload && payload.ok === true && typeof payload.redirect === 'string') {
				window.location.assign(payload.redirect);
				return;
			}
			fail(control, payload && typeof payload.error === 'string' && payload.error
				? payload.error
				: 'passkey sign-in failed');
		}, function () {
			fail(control, 'passkey sign-in failed');
		});
	}

	function fail(control, message) {
		var id = attribute(control, 'data-options');
		var box = id ? document.getElementById(id + '-error') : null;
		if (!box) { return; }
		box.textContent = message;
		box.hidden = false;
	}

	function describe(name) {
		if (name === 'NotAllowedError') { return 'passkey request was cancelled or timed out'; }
		if (name === 'InvalidStateError') { return 'this device already holds a passkey for the account'; }
		if (name === 'SecurityError') { return 'passkey request refused for this origin'; }
		if (name === 'NotSupportedError') { return 'passkey is not supported on this device'; }
		return 'passkey request failed';
	}
})();
