package server

import (
	"context"
	"errors"

	"github.com/npavlov/bulletfarm/control-center/internal/apigen"
	"github.com/npavlov/bulletfarm/control-center/internal/auth"
	"github.com/npavlov/bulletfarm/control-center/internal/store"
)

type DeviceDirectory interface {
	Devices(context.Context) ([]store.PairedDevice, error)
	RevokeDevice(context.Context, string) ([]byte, error)
}

func (a *api) ListDevices(ctx context.Context, _ apigen.ListDevicesRequestObject) (apigen.ListDevicesResponseObject, error) {
	if a.devices == nil {
		return nil, errors.New("device directory unavailable")
	}
	records, err := a.devices.Devices(ctx)
	if err != nil {
		return nil, err
	}
	who, _ := auth.FromContext(ctx)
	devices := make([]apigen.PairedDevice, 0, len(records))
	for _, r := range records {
		devices = append(devices, apigen.PairedDevice{Id: r.ID, Name: r.Name, PairedAt: r.PairedAt, LastSeen: r.LastSeen, Current: who.Kind == "device" && who.Subject == r.ID})
	}
	return apigen.ListDevices200JSONResponse{Devices: devices}, nil
}

func (a *api) RevokeDevice(ctx context.Context, req apigen.RevokeDeviceRequestObject) (apigen.RevokeDeviceResponseObject, error) {
	if a.devices == nil {
		return nil, errors.New("device directory unavailable")
	}
	hash, err := a.devices.RevokeDevice(ctx, req.DeviceId)
	if err != nil {
		return nil, err
	}
	if hash == nil {
		return apigen.RevokeDevice404JSONResponse{Error: "not_found", Message: "No device with that id."}, nil
	}
	a.sessions.End(hash)
	return apigen.RevokeDevice200JSONResponse{Revoked: req.DeviceId}, nil
}
